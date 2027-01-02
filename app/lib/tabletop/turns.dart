import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../random_id.dart';
import 'dice.dart';

/// One entry in the list of turns: a person, or anything with a name.
@immutable
class Turn {
  const Turn({
    required this.id,
    required this.name,
    this.userId,
    this.initiative,
  });

  Turn.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      userId = json['user_id'] as String?,
      initiative = json['initiative'] as int?;

  final String id;
  final String name;

  /// Whoever plays it, who can end this turn.
  final String? userId;

  /// Kept as it is, because the order of the list is what counts.
  final int? initiative;

  Json toJson() => {
    'id': id,
    'name': name,
    'user_id': ?userId,
    'initiative': ?initiative,
  };
}

/// Whose turn it is, and who comes after them. Nothing here changes it in place: the server
/// has the last word.
@immutable
class TurnList {
  const TurnList({
    this.revision = 0,
    this.round = 0,
    this.currentId,
    this.turns = const [],
  });

  TurnList.fromJson(Json json)
    : revision = json['revision'] as int,
      round = json['round'] as int,
      currentId = json['current'] as String?,
      turns = listOf(json['turns'], Turn.fromJson);

  static const most = 50;
  static const nameLength = 64;

  /// Which list this is a change of.
  final int revision;

  /// 0 until the first turn.
  final int round;
  final String? currentId;
  final List<Turn> turns;

  Json toJson() => {
    'revision': revision,
    'round': round,
    'current': currentId,
    'turns': [for (final turn in turns) turn.toJson()],
  };

  int get _place => turns.indexWhere((turn) => turn.id == currentId);

  Turn? get current => _place < 0 ? null : turns[_place];

  /// Who comes after the current one. Null if that is the same one.
  Turn? get next {
    if (turns.isEmpty) return null;
    final next = turns[(_place + 1) % turns.length];
    return next.id == currentId ? null : next;
  }

  bool get isFull => turns.length >= most;
  bool get mayGoBack => _place > 0 || _place == 0 && round > 1;

  TurnList _with({int? round, String? currentId, List<Turn>? turns}) =>
      TurnList(
        revision: revision,
        round: round ?? this.round,
        currentId: currentId ?? this.currentId,
        turns: turns ?? this.turns,
      );

  TurnList at(String id) => _with(currentId: id);

  /// With one entry at the place [to] of the others.
  TurnList moved(String id, {required int to}) {
    final from = turns.indexWhere((turn) => turn.id == id);
    if (from < 0) return this;
    final moved = [...turns];
    final turn = moved.removeAt(from);
    return _with(turns: moved..insert(to.clamp(0, moved.length), turn));
  }

  /// If it was the turn of [id], the next one has it.
  TurnList without(String id) {
    final left = [...turns.where((turn) => turn.id != id)];
    if (left.isEmpty) return TurnList(revision: revision);
    if (id != currentId) return _with(turns: left);
    final isLast = _place == turns.length - 1;
    return _with(
      turns: left,
      currentId: next!.id,
      round: isLast ? round + 1 : round,
    );
  }

  TurnList back() {
    if (!mayGoBack) return this;
    return _place > 0
        ? at(turns[_place - 1].id)
        : _with(currentId: turns.last.id, round: round - 1);
  }

  TurnList restarted() =>
      turns.isEmpty ? this : _with(round: 1, currentId: turns.first.id);

  TurnList shuffled([Random? random]) =>
      _with(turns: [...turns]..shuffle(random ?? Random.secure()));

  /// With everyone of [names], by their id, who is not in it yet, as far as there is room.
  TurnList withPeople(Map<String, String> names) {
    final there = {for (final turn in turns) turn.userId};
    return _with(
      turns: [
        ...turns,
        for (final MapEntry(key: id, value: name) in names.entries)
          if (!there.contains(id)) Turn(id: randomId(), name: name, userId: id),
      ].take(most).toList(),
    );
  }

  TurnList withName(String name) => isFull
      ? this
      : _with(
          turns: [
            ...turns,
            Turn(id: randomId(), name: name),
          ],
        );
}

/// Everything about the table of one call, as this person may see it.
typedef TableDetails = ({
  String? gameMaster,
  TurnList turns,

  /// The oldest first.
  List<DiceRoll> rolls,
});

TableDetails readTable(Json json) => (
  gameMaster: json['game_master'] as String?,
  turns: TurnList.fromJson(json),
  rolls: listOf(json['rolls'], DiceRoll.fromJson),
);
