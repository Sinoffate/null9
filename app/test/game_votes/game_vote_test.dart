import 'package:flutter_test/flutter_test.dart';
import 'package:null9/game_votes/game_vote.dart';
import 'package:null9/game_votes/vote_draft.dart';

void main() {
  GameVote vote({Set<int> games = const {}, Set<int> times = const {}}) =>
      GameVote(
        games: [
          for (final at in [0, 1])
            VotedGame('Game $at', votes: 1, mine: games.contains(at)),
        ],
        times: [
          for (final at in [0, 1])
            VotedTime(
              DateTime(2027, 1, 2 + at, 20),
              votes: 1,
              mine: times.contains(at),
            ),
        ],
        endsAt: DateTime(2027, 1, 2, 18),
        voters: 3,
      );
  List<int> votes(List<VoteOption> options) => [
    for (final one in options) one.votes,
  ];

  group('choosing', () {
    test('a first choice adds a voter', () {
      final after = vote().choosing((games: {1}, times: {0}));
      expect(votes(after.games), [1, 2]);
      expect(votes(after.times), [2, 1]);
      expect(after.voters, 4);
      expect(after.mine.games, {1});
      expect(after.mine.times, {0});
    });

    test('a changed choice keeps the number of voters', () {
      final after = vote(games: {0}).choosing((games: {}, times: {1}));
      expect(votes(after.games), [0, 1]);
      expect(votes(after.times), [1, 2]);
      expect(after.voters, 3);
    });

    test('taking everything back takes the voter away', () {
      final after = vote(games: {0}, times: {1}).choosing(noChoice);
      expect(votes(after.games), [0, 1]);
      expect(votes(after.times), [1, 0]);
      expect(after.voters, 2);
    });
  });

  group('a draft', () {
    /// A Wednesday.
    final now = DateTime(2026, 12, 30, 15, 2, 30);
    VoteDraft draft({
      List<String> games = const ['Valheim', 'Rust'],
      List<DateTime>? times,
      DateTime? endsAt,
    }) => VoteDraft()
      ..games = games
      ..times = times ?? [DateTime(2027, 1, 2, 20)]
      ..chosenEnd = endsAt;

    test('needs two of one kind, and no more than one of the other', () {
      expect(draft().problemAt(now), isNull);
      expect(draft().isReadyAt(now), isTrue);
      expect(draft(games: ['Valheim', ' ']).isReadyAt(now), isFalse);
      expect(draft(times: []).isReadyAt(now), isFalse);
      expect(
        draft(
          games: ['Valheim'],
          times: [DateTime(2027, 1, 2, 20), DateTime(2027, 1, 3, 20)],
        ).isReadyAt(now),
        isTrue,
      );
    });

    test('has nothing twice', () {
      final twins = draft(games: ['Valheim', ' Valheim ']);
      expect(twins.isReadyAt(now), isFalse);
      expect(twins.problemAt(now), 'Two of the games are the same.');
    });

    test('says when one of its times has passed', () {
      final late = draft(times: [DateTime(2026, 12, 30, 15)]);
      expect(late.isReadyAt(now), isFalse);
      expect(late.problemAt(now), 'One of the times has passed.');
    });

    test('offers only ends before the first time', () {
      final soon = draft(times: [DateTime(2026, 12, 31, 20), DateTime(2027)]);
      expect(soon.endsAt(now), [
        DateTime(2026, 12, 30, 15, 15),
        DateTime(2026, 12, 30, 16),
        DateTime(2026, 12, 30, 18),
        DateTime(2026, 12, 31, 18),
        DateTime(2026, 12, 31, 19),
      ]);
      expect(
        draft(times: [DateTime(2026, 12, 30, 15, 10)]).endsAt(now),
        isEmpty,
      );
    });

    test('offers nothing after 14 days', () {
      final ends = draft(times: [DateTime(2027, 2, 20, 20)]).endsAt(now);
      expect(ends.last, DateTime(2027, 1, 12, 18));
      final edge = draft(times: [DateTime(2027, 2, 20, 20)]);
      expect(
        edge.endsAt(DateTime(2026, 12, 30, 19)).last,
        DateTime(2027, 1, 13, 18),
      );
    });

    test('ends tomorrow at 18:00 by itself, or as late as it can', () {
      expect(draft().endAt(now), DateTime(2026, 12, 31, 18));
      expect(
        draft(times: [DateTime(2026, 12, 30, 20)]).endAt(now),
        DateTime(2026, 12, 30, 19),
      );
    });

    test('keeps the end that was chosen, and says when it is too late', () {
      final chosen = draft(endsAt: DateTime(2027, 1, 1, 18));
      expect(chosen.endAt(now), DateTime(2027, 1, 1, 18));
      expect(chosen.isEndTooLate(now), isFalse);
      chosen.times = [...chosen.times, DateTime(2027, 1, 1, 16)];
      expect(chosen.isEndTooLate(now), isTrue);
      expect(chosen.isReadyAt(now), isFalse);
    });
  });
}
