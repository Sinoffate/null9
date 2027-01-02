import 'package:flutter/foundation.dart';

import '../api/models.dart' show Json;

/// Someone who plays this round.
@immutable
class Player {
  const Player(this.userId, {this.rounds = 0, this.hasAnswered = true});

  Player.fromJson(Json json)
    : userId = json['user_id'] as String,
      rounds = json['rounds'] as int,
      hasAnswered = json['answered'] as bool;

  final String userId;

  /// How many they have finished in a row.
  final int rounds;

  /// False for someone who just came in and has not said anything to it.
  final bool hasAnswered;
}

/// Someone who waits for a place.
@immutable
class Waiter {
  const Waiter(this.userId, {this.sitsOut = false});

  Waiter.fromJson(Json json)
    : userId = json['user_id'] as String,
      sitsOut = json['sits_out'] as bool;

  final String userId;

  /// Whether they are passed over until they say that they are back.
  final bool sitsOut;
}

/// What the last press did.
enum StepKind {
  roundOver,
  replaced,
  changed,
  takenBack,

  /// Something that only a newer server knows.
  other;

  static StepKind read(Object? name) => switch (name) {
    'round_over' => roundOver,
    'replaced' => replaced,
    'changed' => changed,
    'taken_back' => takenBack,
    _ => other,
  };
}

typedef LastStep = ({StepKind kind, String userId});

/// For a call with more people than can play at once: who plays, and who comes in next. The
/// server keeps it, and this is how it was at one moment.
@immutable
class WaitingList {
  const WaitingList({
    required this.step,
    required this.seats,
    required this.change,
    this.playing = const [],
    this.waiting = const [],
    this.next = const [],
    this.lastStep,
    this.canTakeBack = false,
  });

  WaitingList.fromJson(Json json)
    : step = json['step'] as String,
      seats = json['seats'] as int,
      change = json['change'] as int,
      playing = [
        for (final one in json['playing'] as List) Player.fromJson(one as Json),
      ],
      waiting = [
        for (final one in json['waiting'] as List) Waiter.fromJson(one as Json),
      ],
      next = [for (final id in json['next'] as List) id as String],
      lastStep = switch (json['last_step']) {
        {'kind': final Object? kind, 'user_id': final String by} => (
          kind: StepKind.read(kind),
          userId: by,
        ),
        _ => null,
      },
      canTakeBack = json['can_take_back'] as bool;

  static const mostSeats = 99;

  /// Goes along with every press, so that two at the same moment count once.
  final String step;

  /// How many can play.
  final int seats;

  /// How many change after each round.
  final int change;

  /// Whoever came in first is the first to go out.
  final List<Player> playing;

  /// In the order in which they come in.
  final List<Waiter> waiting;

  /// Who comes in when this round is over.
  final List<String> next;
  final LastStep? lastStep;
  final bool canTakeBack;

  /// Who makes way when this round is over. Free seats are filled first.
  List<String> get goingOut {
    final free = seats - playing.length;
    return [
      for (final one in playing.take(
        (next.length - free).clamp(0, playing.length),
      ))
        one.userId,
    ];
  }

  Player? player(String userId) =>
      playing.where((one) => one.userId == userId).firstOrNull;

  Waiter? waiter(String userId) =>
      waiting.where((one) => one.userId == userId).firstOrNull;

  bool has(String userId) => player(userId) != null || waiter(userId) != null;
}
