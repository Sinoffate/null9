import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How long a timer takes: rounds, and a break between two of them.
@immutable
class TimerPlan {
  const TimerPlan({
    required this.round,
    this.pause = Duration.zero,
    this.rounds = 1,
    this.name = '',
  });

  static const shortestRound = Duration(minutes: 1);
  static const longestRound = Duration(hours: 4);
  static const longestPause = Duration(hours: 1);
  static const mostRounds = 20;
  static const longestName = 40;

  final Duration round;
  final Duration pause;
  final int rounds;

  /// What it is for. Can be empty.
  final String name;

  /// All of it. There is no break after the last round.
  Duration get length => round * rounds + pause * (rounds - 1);

  /// Such as "Round 2 of 4", or only the name of a timer that doesn't repeat.
  String titleOf(int number) => rounds == 1
      ? name
      : '${name.isEmpty ? 'Round' : name} $number of $rounds';

  Json toJson() => {
    'round_seconds': round.inSeconds,
    'break_seconds': pause.inSeconds,
    'rounds': rounds,
    'name': name,
  };

  @override
  bool operator ==(Object other) =>
      other is TimerPlan &&
      other.round == round &&
      other.pause == pause &&
      other.rounds == rounds &&
      other.name == name;

  @override
  int get hashCode => Object.hash(round, pause, rounds, name);
}

enum TimerPhase { round, pause, over }

/// Where a timer is at one moment.
@immutable
class TimerMoment {
  const TimerMoment(
    this.phase, {
    required this.number,
    required this.left,
    required this.since,
    required this.part,
  });

  final TimerPhase phase;

  /// Of the round, from 1. In a break, the one before it.
  final int number;

  /// Until this round or break ends.
  final Duration left;

  /// How long ago this round or break began, or all of it ended.
  final Duration since;

  /// How much of this round or break is left, from 1 to 0.
  final double part;

  /// Whole seconds, so that it says 0:01 until the very end.
  int get seconds =>
      (left.inMilliseconds / Duration.millisecondsPerSecond).ceil();
}

/// A countdown in a voice channel, as the Null9 server describes it.
@immutable
class CallTimer {
  const CallTimer({
    required this.by,
    required this.startedAt,
    required this.plan,
    this.isStopped = false,
    this.stoppedBy,
  });

  /// A server could send anything, and nothing here may take for ever or divide by zero.
  factory CallTimer.fromJson(Json json) {
    Duration seconds(String key, Duration least, Duration most) => Duration(
      seconds: (json[key] as int).clamp(least.inSeconds, most.inSeconds),
    );
    final name = json['name'] as String? ?? '';
    return CallTimer(
      by: json['by'] as String,
      startedAt: json['started_at'] as int,
      plan: TimerPlan(
        round: seconds(
          'round_seconds',
          TimerPlan.shortestRound,
          TimerPlan.longestRound,
        ),
        pause: seconds('break_seconds', Duration.zero, TimerPlan.longestPause),
        rounds: (json['rounds'] as int).clamp(1, TimerPlan.mostRounds),
        name: String.fromCharCodes(name.runes.take(TimerPlan.longestName)),
      ),
      isStopped: json['stopped'] as bool? ?? false,
      stoppedBy: json['stopped_by'] as String?,
    );
  }

  /// The user id of the person who started it.
  final String by;

  /// By the server's clock, in milliseconds since 1970.
  final int startedAt;
  final TimerPlan plan;
  final bool isStopped;

  /// Null too once that person has deleted their account.
  final String? stoppedBy;

  /// Whether both are the same countdown, stopped or not.
  bool isSameAs(CallTimer? other) =>
      other != null && other.startedAt == startedAt && other.by == by;

  /// Where it is at [now], by the server's clock in milliseconds since 1970.
  TimerMoment at(int now) {
    final gone = Duration(milliseconds: max(0, now - startedAt));
    final TimerPlan(:round, :pause, :rounds, :length) = plan;
    if (gone >= length) {
      return TimerMoment(
        TimerPhase.over,
        number: rounds,
        left: Duration.zero,
        since: gone - length,
        part: 0,
      );
    }
    final both = round + pause;
    final number = gone.inMilliseconds ~/ both.inMilliseconds;
    final since = gone - both * number;
    final isPause = since >= round;
    final whole = isPause ? pause : round;
    final into = isPause ? since - round : since;
    final left = whole - into;
    return TimerMoment(
      isPause ? TimerPhase.pause : TimerPhase.round,
      number: number + 1,
      left: left,
      since: into,
      part: left.inMilliseconds / whole.inMilliseconds,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CallTimer &&
      isSameAs(other) &&
      other.plan == plan &&
      other.isStopped == isStopped &&
      other.stoppedBy == stoppedBy;

  @override
  int get hashCode => Object.hash(by, startedAt, plan, isStopped, stoppedBy);
}

/// Such as "11:42", or "1:05:00" from an hour on.
String clockText(int seconds) {
  String two(int number) => '$number'.padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes < 60
      ? '$minutes:${two(seconds % 60)}'
      : '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}';
}

/// The same for a screen reader, such as "11 minutes 42 seconds".
String spokenTime(int seconds) {
  String count(int number, String unit) =>
      '$number $unit${number == 1 ? '' : 's'}';
  final parts = [
    if (seconds >= 3600) count(seconds ~/ 3600, 'hour'),
    if (seconds % 3600 >= 60) count(seconds % 3600 ~/ 60, 'minute'),
    if (seconds % 60 > 0 || seconds == 0) count(seconds % 60, 'second'),
  ];
  return parts.join(' ');
}
