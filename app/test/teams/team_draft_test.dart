import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/teams/team_draft.dart';
import 'package:null9/teams/team_models.dart';

void main() {
  List<int> sizes(TeamDraft draft) =>
      [for (final team in draft.teams) team.people.length]..sort();

  TeamDraft draftOf(int people) => TeamDraft(
    here: [for (var n = 0; n < people; n++) 'p$n'],
    random: Random(1),
  );

  test('puts everyone into two teams of about the same size', () {
    final draft = draftOf(5);
    expect([for (final team in draft.teams) team.name], ['Team 1', 'Team 2']);
    expect(sizes(draft), [2, 3]);
    expect(draft.staying, isEmpty);
    expect(
      {for (final team in draft.teams) ...team.people},
      {'p0', 'p1', 'p2', 'p3', 'p4'},
    );
  });

  test('never has more teams than people, or more than eight', () {
    final three = draftOf(3)..count = 7;
    expect(sizes(three), [1, 1, 1]);
    three.count = 1;
    expect(three.count, 2);
    expect((draftOf(20)..count = 12).count, 8);
  });

  test('leaves those who stay where they are when it shuffles again', () {
    final draft = draftOf(5)..move('p2', null);
    expect(draft.staying, ['p2']);
    for (var n = 0; n < 10; n++) {
      draft.shuffle();
      expect(draft.staying, ['p2']);
      expect(sizes(draft), [2, 2]);
    }
    expect(draft.mostTeams, 4);
  });

  test('moves one person and nobody else', () {
    final draft = draftOf(4);
    final [first, second] = [
      for (final team in draft.teams) [...team.people],
    ];
    draft.move(first.first, 1);
    expect(draft.teams[0].people, [first.last]);
    expect(draft.teams[1].people, [...second, first.first]);
    draft
      ..move(first.last, 1)
      ..move('nobody', 0);
    expect(draft.teams[0].people, isEmpty);
    expect(draft.emptyTeam, 'Team 1');
  });

  test('has newcomers stay, and lets go of those who left', () {
    final draft = draftOf(4);
    final before = [
      for (final team in draft.teams)
        [
          for (final id in team.people)
            if (id != 'p1') id,
        ],
    ];
    draft.keepUp(['p0', 'p2', 'p3', 'new']);
    expect([for (final team in draft.teams) team.people], before);
    expect(draft.staying, ['new']);
  });

  test('starts from the teams that are there, without shuffling', () {
    final draft = TeamDraft(
      here: ['vee'],
      existing: const [
        Team('Red', ['ann', 'tess'], channelId: 'r'),
        Team('Blue', [], channelId: 'b'),
      ],
      random: Random(1),
    );
    expect(draft.teams[0].people, ['ann', 'tess']);
    expect(draft.staying, ['vee']);
    // An empty channel of a team stays, and nobody has to be in it.
    expect(draft.emptyTeam, isNull);
    draft.count = 1;
    expect(draft.count, 2);
    draft.move('vee', 1);
    expect(draft.teams[1].people, ['vee']);
    // Only bringing back takes someone out of a team.
    draft.move('ann', null);
    expect(draft.staying, isEmpty);
    draft.count = 3;
    expect(draft.teams[2].name, 'Team 1');
    expect(draft.teams[2].channelId, isNull);
  });
}
