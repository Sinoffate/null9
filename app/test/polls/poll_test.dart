import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';

void main() {
  Poll poll({bool several = false, Set<int> mine = const {}}) => Poll(
    question: 'When?',
    several: several,
    endsAt: DateTime(2027),
    voters: 3,
    answers: [
      for (final at in [0, 1, 2])
        PollAnswer(text: '$at', votes: 1, mine: mine.contains(at)),
    ],
  );
  List<int> votes(Poll poll) => [for (final one in poll.answers) one.votes];

  test('a first vote adds a voter', () {
    final after = poll().choosing({1});
    expect(votes(after), [1, 2, 1]);
    expect(after.voters, 4);
    expect(after.mine, {1});
  });

  test('a moved vote keeps the number of voters', () {
    final after = poll(mine: {0}).choosing({1});
    expect(votes(after), [0, 2, 1]);
    expect(after.voters, 3);
    expect(after.mine, {1});
  });

  test('taking a vote back takes the voter away', () {
    final after = poll(mine: {0, 2}, several: true).choosing({});
    expect(votes(after), [0, 1, 0]);
    expect(after.voters, 2);
    expect(after.mine, <int>{});
  });

  test('what the server already counts is not counted twice', () {
    final after = poll(mine: {1}).choosing({1});
    expect(votes(after), [1, 1, 1]);
    expect(after.voters, 3);
  });
}
