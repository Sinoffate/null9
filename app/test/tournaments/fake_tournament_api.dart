import 'dart:async';

import 'package:null9/api/null9_api.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/tournaments/tournament_api.dart';

import '../fake_null9_api.dart';

typedef MatchPlan = ({int round, int place, MatchSide first, MatchSide second});

/// Who meets whom, as in `server/src/brackets.rs`.
List<MatchPlan> planOf(TournamentKind kind, int entrants) {
  final plan = <MatchPlan>[];
  if (kind == TournamentKind.everyone) {
    final seats = entrants + entrants % 2;
    for (var round = 0; round < seats - 1; round++) {
      int at(int seat) => seat == 0 ? 0 : 1 + (seat - 1 + round) % (seats - 1);
      var place = 0;
      for (var seat = 0; seat < seats ~/ 2; seat++) {
        final (a, b) = (at(seat), at(seats - 1 - seat));
        if (a >= entrants || b >= entrants) continue;
        plan.add((
          round: round,
          place: place++,
          first: MatchSide(entrant: a),
          second: MatchSide(entrant: b),
        ));
      }
    }
    return plan;
  }
  var order = [0];
  while (order.length < entrants) {
    final last = order.length * 2 - 1;
    order = [
      for (final one in order) ...[one, last - one],
    ];
  }
  var left = [
    for (final one in order) one < entrants ? MatchSide(entrant: one) : null,
  ];
  for (var round = 0; left.length > 1; round++) {
    final next = <MatchSide?>[];
    for (var at = 0; at < left.length; at += 2) {
      final (first, second) = (left[at], left[at + 1]);
      if (first != null && second != null) {
        next.add(MatchSide(winnerOf: plan.length));
        plan.add((round: round, place: at ~/ 2, first: first, second: second));
      } else {
        next.add(first ?? second);
      }
    }
    left = next;
  }
  return plan;
}

/// A tournament as the server would send it, with [results] by the number of their match.
Tournament tournamentWith(
  List<Entrant> entrants, {
  TournamentKind kind = TournamentKind.loserIsOut,
  Map<int, MatchResult> results = const {},
  Map<int, int> versions = const {},
  String id = 't1',
  String channelId = 'netcode',
  String title = 'Rocket League cup',
  String madeBy = 'mako',
  bool playersReport = false,
}) {
  final matches = <TournamentMatch>[];
  final hasEarlier = <int>{};
  for (final (number, match) in planOf(kind, entrants.length).indexed) {
    MatchSide known(MatchSide side) => switch (side.winnerOf) {
      final from? => MatchSide(entrant: results[from]?.winner, winnerOf: from),
      null => side,
    };
    final sides = (known(match.first), known(match.second));
    final both = [?sides.$1.entrant, ?sides.$2.entrant];
    final result = results[number];
    final isOpen = result == null;
    final isNext = isOpen && both.length == 2 && !both.any(hasEarlier.contains);
    if (isOpen) hasEarlier.addAll(both);
    matches.add(
      TournamentMatch(
        number: number,
        round: match.round,
        place: match.place,
        sides: sides,
        version: versions[number] ?? 0,
        isNext: isNext,
        result: result,
      ),
    );
  }
  return Tournament(
    id: id,
    channelId: channelId,
    title: title,
    kind: kind,
    madeBy: madeBy,
    playersReport: playersReport,
    entrants: entrants,
    matches: matches,
  );
}

List<Entrant> guests(int count) => [
  for (var at = 1; at <= count; at++) Entrant(name: 'Guest $at'),
];

/// [count] guests, where the first side of every match wins.
Tournament playedOut(TournamentKind kind, int count) {
  final results = <int, MatchResult>{};
  while (true) {
    final now = tournamentWith(guests(count), kind: kind, results: results);
    if (now.isOver) return now;
    final match = now.next.first;
    results[match.number] = MatchResult(winner: match.sides.$1.entrant);
  }
}

/// Keeps tournaments like the server, and notes each request in the same log.
class FakeTournamentApi implements TournamentApi {
  FakeTournamentApi(this._server);

  final FakeNull9Api _server;
  final Map<String, Tournament> all = {};

  /// Thrown by the next change only.
  ApiException? refusal;

  /// Holds back every answer until it completes.
  Completer<void>? hold;

  void put(Tournament tournament) => all[tournament.id] = tournament;

  Future<void> _note(String what) async {
    _server.check(what);
    await hold?.future;
  }

  Future<void> _change(String what) async {
    await _note(what);
    if (refusal case final refusal?) {
      this.refusal = null;
      throw refusal;
    }
  }

  Tournament _find(String id) =>
      all[id] ??
      (throw const ApiException(ApiProblem.notFound, 'It is not there.'));

  static Map<int, MatchResult> resultsOf(Tournament of) => {
    for (final match in of.matches) match.number: ?match.result,
  };

  Tournament change(
    String id, {
    Map<int, MatchResult>? results,
    Map<int, int>? versions,
    List<Entrant>? entrants,
    bool? playersReport,
  }) {
    final old = _find(id);
    return all[id] = tournamentWith(
      entrants ?? old.entrants,
      kind: old.kind,
      results: results ?? resultsOf(old),
      versions:
          versions ?? {for (final one in old.matches) one.number: one.version},
      id: id,
      channelId: old.channelId,
      title: old.title,
      madeBy: old.madeBy,
      playersReport: playersReport ?? old.playersReport,
    );
  }

  @override
  Future<List<TournamentSummary>> list(String serverId) async {
    await _note('tournaments of $serverId');
    final entries = [
      for (final one in all.values.toList().reversed)
        TournamentSummary(
          id: one.id,
          channelId: one.channelId,
          title: one.title,
          kind: one.kind,
          madeBy: one.madeBy,
          playersReport: one.playersReport,
          entrants: one.entrants.length,
          matches: one.matches.length,
          played: one.played,
          isOver: one.isOver,
          winners: [for (final at in one.winners) one.entrants[at]],
          ownOpponent: [
            for (final match in one.next)
              for (final (at, side) in match.bothSides.indexed)
                if (one.isIn(_server.account.id, side.entrant))
                  one.entrants[match.bothSides[1 - at].entrant!],
          ].firstOrNull,
        ),
    ];
    return [
      ...entries.where((one) => !one.isOver),
      ...entries.where((one) => one.isOver),
    ];
  }

  @override
  Future<Tournament> get(String id) async {
    await _note('tournament $id');
    return _find(id);
  }

  @override
  Future<Tournament> create(
    String channelId, {
    required String title,
    required TournamentKind kind,
    required List<Entrant> entrants,
  }) async {
    final who = [
      for (final one in entrants)
        [
          ?one.name,
          if (one.userIds.isNotEmpty) '(${one.userIds.join(' ')})',
        ].join(' '),
    ];
    await _change(
      'make ${kind.name} "$title" in $channelId: ${who.join(', ')}',
    );
    final made = tournamentWith(
      entrants,
      kind: kind,
      id: 'made',
      channelId: channelId,
      title: title,
      madeBy: _server.account.id,
    );
    put(made);
    return made;
  }

  @override
  Future<Tournament> letPlayersReport(String id, {required bool on}) async {
    await _change('let players report in $id: $on');
    return change(id, playersReport: on);
  }

  @override
  Future<Tournament> setResult(
    String id,
    TournamentMatch match,
    MatchResult? result,
  ) async {
    await _change(
      'result ${match.number} of $id at ${match.version}: '
      '${result == null ? 'none' : '${result.winner} ${result.scores}'}',
    );
    final now = _find(id);
    if (now.matches[match.number].version != match.version) {
      throw const ApiException(
        ApiProblem.conflict,
        'That match has just changed. Look at it again.',
      );
    }
    final results = resultsOf(now)..remove(match.number);
    if (result != null) results[match.number] = result;
    return change(
      id,
      results: results,
      versions: {
        for (final one in now.matches) one.number: one.version,
        match.number: match.version + 1,
      },
    );
  }

  @override
  Future<void> leave(String id) async {
    await _change('leave $id');
    change(
      id,
      entrants: [
        for (final one in _find(id).entrants)
          Entrant(
            name: one.name,
            userIds: [
              for (final who in one.userIds)
                if (who != _server.account.id) who,
            ],
          ),
      ],
    );
  }

  @override
  Future<void> delete(String id) async {
    await _change('delete $id');
    all.remove(id);
  }
}
