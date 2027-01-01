import 'package:flutter_test/flutter_test.dart';
import 'package:null9/tournaments/models.dart';

import 'fake_tournament_api.dart';

Map<String, Object?> _match(int number, {int? winnerOf, Object? result}) => {
  'number': number,
  'round': number,
  'place': 0,
  'version': 3,
  'is_next': number == 0,
  'sides': [
    {'entrant': 0, 'winner_of': null},
    {'entrant': winnerOf == null ? 2 : null, 'winner_of': winnerOf},
  ],
  'result': result,
};

Map<String, Object?> _json(List<Object?> matches) => {
  'id': 't1',
  'channel_id': 'netcode',
  'title': 'Cup',
  'kind': 'knockout',
  'made_by': 'ann',
  'players_report': true,
  'created_at': '2026-12-30T12:00:00Z',
  'entrants': [
    {
      'name': null,
      'user_ids': ['ann'],
    },
    {
      'name': 'The Diggers',
      'user_ids': ['mako', 'tess'],
    },
    {'name': 'Kit', 'user_ids': <String>[]},
  ],
  'matches': matches,
};

void main() {
  test('reads a tournament', () {
    final read = Tournament.fromJson(
      _json([
        _match(
          0,
          result: {
            'winner': 2,
            'scores': [1, 3],
          },
        ),
        _match(1, winnerOf: 0),
      ]),
    );
    expect(read.kind, TournamentKind.loserIsOut);
    expect(read.playersReport, isTrue);
    expect(read.entrants[1].name, 'The Diggers');
    expect(read.entrants[1].userIds, ['mako', 'tess']);
    final first = read.matches.first;
    expect(first.version, 3);
    expect(first.result, const MatchResult(winner: 2, scores: (1, 3)));
    expect(first.isKnown, isTrue);
    expect(read.matches.last.isKnown, isFalse);
    expect(read.after(first), same(read.matches.last));
    expect(read.after(read.matches.last), isNull);
  });

  test('refuses what the screens could not draw', () {
    for (final matches in [
      <Object?>[],
      [_match(1)],
      [_match(0, winnerOf: 0)],
      [_match(0, winnerOf: 1), _match(1)],
      // More rounds than three can need, and a place that a final doesn't have.
      [
        {..._match(0), 'round': 2},
      ],
      [
        {..._match(0), 'round': 1000000000},
      ],
      [
        _match(0),
        {..._match(1, winnerOf: 0), 'place': 1},
      ],
      // Nobody could know who plays here.
      [
        {
          ..._match(0),
          'sides': [
            {'entrant': 0, 'winner_of': null},
            {'entrant': null, 'winner_of': null},
          ],
        },
      ],
      [
        _match(0, result: {'winner': 3, 'scores': null}),
      ],
      [
        _match(
          0,
          result: {
            'winner': 0,
            'scores': [1],
          },
        ),
      ],
    ]) {
      expect(() => Tournament.fromJson(_json(matches)), throwsFormatException);
    }
  });

  test('refuses more than the largest one, and rounds without end', () {
    Tournament read(int entrants, {String kind = 'knockout', int round = 0}) =>
        Tournament.fromJson({
          ..._json([
            {..._match(0), 'round': round},
          ]),
          'kind': kind,
          'entrants': [
            for (var at = 0; at < entrants; at++)
              {'name': 'Guest $at', 'user_ids': <String>[]},
          ],
        });
    expect(read(mostEntrants).entrants, hasLength(mostEntrants));
    expect(() => read(mostEntrants + 1), throwsFormatException);
    expect(read(4, kind: 'everyone', round: 2).rounds, 3);
    expect(
      () => read(4, kind: 'everyone', round: 1 << 40),
      throwsFormatException,
    );
  });

  test('leaves out kinds of a newer server in the list', () {
    Map<String, Object?> entry(String kind) => {
      ..._json(const []),
      'kind': kind,
      'entrants': 3,
      'matches': 2,
      'played': 1,
      'is_over': false,
      'winners': <Object?>[],
      'own_next': {
        'number': 1,
        'opponent': {'name': 'Kit', 'user_ids': <String>[]},
      },
    };
    final list = TournamentSummary.listFrom({
      'tournaments': [entry('swiss'), entry('everyone')],
    });
    expect(list.single.kind, TournamentKind.everyone);
    expect(list.single.ownOpponent!.name, 'Kit');
  });

  test('knows who skips the first round, for every number', () {
    for (var count = fewestEntrants; count <= mostEntrants; count++) {
      final all = tournamentWith(guests(count));
      final places = 1 << (all.rounds - 1);
      final skips = all.skips;
      // The first ones in the list, each at a place that no match has.
      expect([for (final skip in skips) skip.entrant]..sort(), [
        for (var at = 0; at < skips.length; at++) at,
      ], reason: '$count');
      expect(
        {
          for (final skip in skips) skip.place,
          for (final match in all.inRound(0)) match.place,
        },
        {for (var place = 0; place < places; place++) place},
        reason: '$count',
      );
      expect(skips.length + all.inRound(0).length, places, reason: '$count');
    }
  });

  test('knows who won, for every number', () {
    for (final kind in TournamentKind.values) {
      for (var count = fewestEntrants; count <= mostEntrants; count++) {
        final all = playedOut(kind, count);
        expect(all.isOver, isTrue);
        expect(all.winners, isNotEmpty, reason: '$kind $count');
        if (all.isBracket) expect(all.winners.length, 1);
      }
    }
  });

  test('puts wins before draws in a table, and shares places', () {
    // 0 against 3, 1 against 2, then 0 against 1, and so on.
    final table = tournamentWith(guests(4), kind: TournamentKind.everyone);
    int between(int a, int b) =>
        table.matches.indexWhere((match) => match.has(a) && match.has(b));
    final now = tournamentWith(
      guests(4),
      kind: TournamentKind.everyone,
      results: {
        between(0, 3): const MatchResult(winner: null),
        between(1, 2): const MatchResult(winner: 2),
        between(0, 1): const MatchResult(winner: null),
      },
    );
    expect(now.standings, [
      (place: 1, entrant: 2, won: 1, drawn: 0, lost: 0),
      (place: 2, entrant: 0, won: 0, drawn: 2, lost: 0),
      (place: 3, entrant: 1, won: 0, drawn: 1, lost: 1),
      (place: 3, entrant: 3, won: 0, drawn: 1, lost: 0),
    ]);
    expect(now.winners, isEmpty);
  });
}
