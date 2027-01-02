import 'package:flutter/foundation.dart';

import '../api/models.dart' show Json;

/// Some people of a call, to show or to move.
@immutable
class Team {
  const Team(this.name, this.people, {this.channelId});

  Team.fromJson(Json json)
    : name = json['name'] as String,
      people = [for (final id in json['people'] as List) id as String],
      channelId = null;

  final String name;

  /// User ids.
  final List<String> people;

  /// Null for a team that has no channel yet.
  final String? channelId;

  /// For showing it to the others.
  Json get shown => {'name': name, 'people': people};

  /// For moving its people.
  Json get target => {
    if (channelId case final id?) 'channel_id': id else 'name': name,
    'people': people,
  };

  @override
  bool operator ==(Object other) =>
      other is Team &&
      other.name == name &&
      other.channelId == channelId &&
      listEquals(other.people, people);

  @override
  int get hashCode => Object.hash(name, channelId, Object.hashAll(people));

  @override
  String toString() => '$name: ${people.join(', ')}';
}

/// Teams that someone shows to everyone in a call, without moving anyone.
@immutable
class ShownTeams {
  const ShownTeams(this.by, this.teams);

  ShownTeams.fromJson(Json json)
    : by = json['by'] as String,
      teams = [
        for (final team in json['teams'] as List) Team.fromJson(team as Json),
      ];

  final String by;
  final List<Team> teams;

  @override
  bool operator ==(Object other) =>
      other is ShownTeams && other.by == by && listEquals(other.teams, teams);

  @override
  int get hashCode => Object.hash(by, Object.hashAll(teams));
}

/// What the server asks someone who shares a screen: whether they move too.
typedef TeamQuestion = ({String toChannelId, String by});

/// A channel that is split into teams.
@immutable
class SplitNow {
  const SplitNow(
    this.teams, {
    this.isEnding = false,
    this.waiting = const {},
    this.question,
  });

  SplitNow.fromJson(Json json)
    : teams = [for (final id in json['teams'] as List) id as String],
      isEnding = json['is_ending'] as bool,
      waiting = {
        for (final id in json['waiting'] as List? ?? const []) id as String,
      },
      question = switch (json['question']) {
        final Json question => (
          toChannelId: question['to_channel_id'] as String,
          by: question['by'] as String,
        ),
        _ => null,
      };

  /// The channels of the teams, in their order.
  final List<String> teams;

  /// Whether everyone was brought back, so that the channels go once they are empty.
  final bool isEnding;

  /// Who was asked and has not answered. Only people who may move others hear of it.
  final Set<String> waiting;

  /// What this person is asked.
  final TeamQuestion? question;

  @override
  bool operator ==(Object other) =>
      other is SplitNow &&
      listEquals(other.teams, teams) &&
      other.isEnding == isEnding &&
      setEquals(other.waiting, waiting) &&
      other.question == question;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(teams),
    isEnding,
    Object.hashAllUnordered(waiting),
    question,
  );
}

/// What came of moving someone.
enum MoveResult {
  moved,

  /// They share something, or rank too high to be moved, and have a minute to answer.
  asked,

  /// They were there already.
  there,

  /// They are in none of these calls any more.
  elsewhere,
  refused;

  /// People by what came of it. Leaves out what only a newer server says.
  static Map<String, MoveResult> readAll(List<Object?> people) => {
    for (final one in people.cast<Json>())
      one['user_id'] as String: ?values.asNameMap()[one['result']],
  };
}
