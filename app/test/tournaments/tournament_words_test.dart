import 'package:flutter_test/flutter_test.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/tournaments/tournament_words.dart';

import 'fake_tournament_api.dart';

const _names = {
  'ann': 'Ann',
  'mako': 'Mako',
  'orrin': 'Orrin',
  'tess': 'Tess',
  'vee': 'Vee',
  'dax': 'Dax',
};

TournamentWords _of(Tournament tournament, {String ownId = 'ann'}) =>
    TournamentWords(
      tournament,
      ownId: ownId,
      nameOf: (id) => _names[id] ?? 'Someone',
    );

/// The seven of the drawings: Ann, Mako, Orrin, Tess, Vee, Dax and Kit.
Tournament cup([Map<int, MatchResult> results = const {}]) => tournamentWith([
  for (final id in _names.keys) Entrant(userIds: [id]),
  const Entrant(name: 'Kit'),
], results: results);

void main() {
  test('names entrants', () {
    final words = _of(
      tournamentWith(const [
        Entrant(userIds: ['ann']),
        Entrant(userIds: ['vee']),
        Entrant(name: 'Kit'),
        Entrant(name: 'The Diggers', userIds: ['ann', 'mako']),
        Entrant(),
      ]),
    );
    expect(
      [for (var at = 0; at < 5; at++) words.name(at)],
      ['Ann', 'Vee', 'Kit', 'The Diggers', 'Someone who left'],
    );
    expect(
      [for (var at = 0; at < 5; at++) words.nameOrYou(at)],
      [
        'Ann (you)',
        'Vee',
        'Kit',
        'The Diggers (your team)',
        'Someone who left',
      ],
    );
    expect(words.howMany, '5 teams');
    expect(_of(cup()).howMany, '7 people');
  });

  test('names the rounds from the end', () {
    List<String> rounds(int count) {
      final words = _of(tournamentWith(guests(count)));
      return [
        for (var round = 0; round < words.of.rounds; round++)
          words.round(round),
      ];
    }

    expect(rounds(2), ['Final']);
    expect(rounds(3), ['Semifinals', 'Final']);
    expect(rounds(8), ['Quarterfinals', 'Semifinals', 'Final']);
    expect(rounds(9).first, 'Round of 16');
    expect(rounds(17).take(2), ['First round', 'Round of 16']);
    expect(rounds(32).length, 5);
  });

  test('says which match it is', () {
    final words = _of(cup());
    expect(
      [for (final match in words.of.matches) words.match(match)],
      [
        'Quarterfinal 1 of 3',
        'Quarterfinal 2 of 3',
        'Quarterfinal 3 of 3',
        'Semifinal 1 of 2',
        'Semifinal 2 of 2',
        'Final',
      ],
    );
  });

  test('says who plays, also before it is known', () {
    final words = _of(cup());
    final [first, _, _, semi, _, last] = words.of.matches;
    expect(words.pair(first), 'Tess against Vee');
    expect(words.side(semi.sides.$1), 'Ann (you)');
    expect(words.side(semi.sides.$2), 'Winner of Tess and Vee');
    expect(words.side(last.sides.$1), 'Winner of semifinal 1');
  });

  test('says what the person can do now', () {
    var words = _of(cup());
    expect(words.now, 'Next: Tess against Vee, Mako against Kit and 1 more');
    expect(words.then, isNull);

    words = _of(cup(), ownId: 'tess');
    expect(words.now, 'You play Vee now');
    expect(words.then, 'Whoever wins meets Ann.');

    // Vee beat Tess.
    words = _of(cup({0: const MatchResult(winner: 4)}));
    expect(words.now, 'You play Vee now');
    expect(words.then, 'Whoever wins meets the winner of the other semifinal.');
    expect(words.of.next.length, 3);
  });

  test('says who won', () {
    final over = playedOut(TournamentKind.loserIsOut, 5);
    expect(_of(over).now, 'Guest 1 won');

    final shared = tournamentWith(
      guests(3),
      kind: TournamentKind.everyone,
      results: {
        for (var at = 0; at < 3; at++) at: const MatchResult(winner: null),
      },
    );
    expect(
      _of(shared).now,
      'Guest 1, Guest 2 and Guest 3 share the first place',
    );
    final own = tournamentWith(
      const [
        Entrant(userIds: ['ann']),
        Entrant(name: 'Kit'),
      ],
      results: {0: const MatchResult(winner: 0)},
    );
    expect(_of(own).now, 'You won');
  });

  test('puts the score of the winner first', () {
    String said(MatchResult result) {
      final words = _of(cup({0: result}));
      return words.result(words.of.matches.first);
    }

    expect(said(const MatchResult(winner: 4)), 'Vee won');
    expect(
      said(const MatchResult(winner: 4, scores: (1, 2))),
      'Vee won, 2 to 1',
    );
    expect(
      said(const MatchResult(winner: 3, scores: (1, 2))),
      'Tess won, 1 to 2',
    );
    final table = tournamentWith(
      guests(2),
      kind: TournamentKind.everyone,
      results: {0: const MatchResult(winner: null, scores: (5, 5))},
    );
    expect(_of(table).result(table.matches.first), 'A draw, 5 to 5');
  });

  test('says who will skip a round, for every number', () {
    expect(whoSkips(2), 'The two play the final.');
    expect(whoSkips(4), 'The first two can only meet in the final.');
    expect(
      whoSkips(7),
      'With 7, the first in the list skips a round. The first two can only '
      'meet in the final.',
    );
    expect(
      whoSkips(5),
      'With 5, the first 3 in the list skip a round. The first two can only '
      'meet in the final.',
    );
    for (var count = fewestEntrants; count <= mostEntrants; count++) {
      expect(
        skippedBy(count),
        tournamentWith(guests(count)).skips.length,
        reason: '$count',
      );
    }
  });
}
