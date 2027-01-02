import 'dart:math';

import 'package:flutter/foundation.dart';

import 'team_models.dart';

/// Who will be in which team, while someone still changes it. Nothing here moves anyone.
class TeamDraft extends ChangeNotifier {
  /// Shuffles everyone in [here] into two teams, or starts from [existing] ones, with
  /// [here] as the people who are in none of them.
  TeamDraft({
    required Iterable<String> here,
    List<Team> existing = const [],
    Random? random,
  }) : _random = random ?? Random(),
       _leastTeams = max(2, existing.length),
       _placed = {for (final team in existing) ...team.people},
       _teams = [
         for (final team in existing)
           Team(team.name, [...team.people], channelId: team.channelId),
       ] {
    if (existing.isEmpty) {
      _deal([...here], 2);
    } else {
      _staying.addAll(here);
    }
  }

  static const _mostTeams = 8;

  final Random _random;
  final int _leastTeams;

  /// Who is in the channel of a team already. Only bringing everyone back leads out of it.
  final Set<String> _placed;
  List<Team> _teams;
  final List<String> _staying = [];

  List<Team> get teams => List.unmodifiable(_teams);

  /// Who stays in the channel, such as someone who only watches.
  List<String> get staying => List.unmodifiable(_staying);

  List<String> get _players => [for (final team in _teams) ...team.people];

  int get leastTeams => _leastTeams;

  /// Never more teams than there are people for them.
  int get mostTeams => max(_leastTeams, min(_mostTeams, _players.length));

  int get count => _teams.length;

  /// Shuffles, because a new team needs people from the others.
  set count(int count) {
    final wanted = count.clamp(leastTeams, mostTeams);
    if (wanted == _teams.length) return;
    _deal(_players, wanted);
    notifyListeners();
  }

  void shuffle() {
    _deal(_players, min(count, mostTeams));
    notifyListeners();
  }

  void _deal(List<String> players, int count) {
    players.shuffle(_random);
    final old = _teams;
    final names = {for (final team in old.take(count)) team.name};
    String freeName() {
      var number = 1;
      while (!names.add('Team $number')) {
        number++;
      }
      return 'Team $number';
    }

    _teams = [
      for (var at = 0; at < count; at++)
        Team(at < old.length ? old[at].name : freeName(), [
          for (var next = at; next < players.length; next += count)
            players[next],
        ], channelId: at < old.length ? old[at].channelId : null),
    ];
  }

  /// The place of someone's team, or null for someone who stays.
  int? teamOf(String id) {
    final at = _teams.indexWhere((team) => team.people.contains(id));
    return at < 0 ? null : at;
  }

  bool mayMove(String id, int? team) =>
      teamOf(id) != team && (team != null || !_placed.contains(id));

  /// Puts someone into a team, or lets them stay where [team] is null.
  void move(String id, int? team) {
    final from = teamOf(id);
    if (from == null && !_staying.contains(id) || !mayMove(id, team)) return;
    (from == null ? _staying : _teams[from].people).remove(id);
    (team == null ? _staying : _teams[team].people).add(id);
    notifyListeners();
  }

  /// Follows who is there now. Nobody else changes their place.
  void keepUp(Iterable<String> everyone) {
    final now = {...everyone};
    final known = {..._staying, ..._players};
    if (setEquals(now, known)) return;
    bool isGone(String id) => !now.contains(id);
    _staying
      ..removeWhere(isGone)
      ..addAll(now.where((id) => !known.contains(id)));
    for (final team in _teams) {
      team.people.removeWhere(isGone);
    }
    notifyListeners();
  }

  /// The name of a new team without anyone, which can't be made.
  String? get emptyTeam => _teams
      .where((team) => team.channelId == null && team.people.isEmpty)
      .firstOrNull
      ?.name;
}
