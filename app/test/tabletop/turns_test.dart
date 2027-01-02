import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/tabletop/turns.dart';

void main() {
  const tess = Turn(id: 'a', name: 'Tess', userId: 'tess');
  const troll = Turn(id: 'b', name: 'Cave troll', initiative: 12);
  const mako = Turn(id: 'c', name: 'Mako', userId: 'mako');
  const list = TurnList(
    revision: 4,
    round: 2,
    currentId: 'b',
    turns: [tess, troll, mako],
  );

  List<String> ids(TurnList of) => [for (final turn in of.turns) turn.id];

  test('is read and written as the server has it', () {
    final json = {
      'revision': 4,
      'round': 2,
      'current': 'b',
      'turns': [
        {'id': 'a', 'name': 'Tess', 'user_id': 'tess'},
        {'id': 'b', 'name': 'Cave troll', 'initiative': 12},
        {'id': 'c', 'name': 'Mako', 'user_id': 'mako'},
      ],
    };
    expect(TurnList.fromJson(json).toJson(), json);
    expect(list.toJson(), json);
  });

  test('knows whose turn it is and who comes then', () {
    expect(list.current, troll);
    expect(list.next, mako);
    expect(list.at('c').next, tess);
    expect(const TurnList(turns: [tess]).current, isNull);
    expect(const TurnList(turns: [tess]).next, tess);
    // It would say the same name twice.
    expect(const TurnList(turns: [tess], currentId: 'a').next, isNull);
  });

  test('moves an entry, and the turn stays with whoever has it', () {
    final moved = list.moved('b', to: 0);
    expect(ids(moved), ['b', 'a', 'c']);
    expect(moved.current, troll);
    expect(ids(list.moved('a', to: 2)), ['b', 'c', 'a']);
    expect(ids(list.moved('a', to: 9)), ['b', 'c', 'a']);
    expect(ids(list.moved('gone', to: 0)), ['a', 'b', 'c']);
  });

  test('gives the turn on when its entry is taken out', () {
    final without = list.without('b');
    expect(ids(without), ['a', 'c']);
    expect(without.current, mako);
    expect(without.round, 2);
    final around = list.at('c').without('c');
    expect(around.current, tess);
    expect(around.round, 3);
    expect(
      const TurnList(turns: [tess], currentId: 'a').without('a').current,
      isNull,
    );
  });

  test('goes back one, also into the round before', () {
    expect(list.back().current, tess);
    final round = list.at('a').back();
    expect(round.current, mako);
    expect(round.round, 1);
    final first = const TurnList(round: 1, currentId: 'a', turns: [tess, mako]);
    expect(first.back().current, tess);
    expect(first.mayGoBack, isFalse);
    expect(list.mayGoBack, isTrue);
  });

  test('starts again with the first entry', () {
    final again = list.restarted();
    expect(again.round, 1);
    expect(again.current, tess);
  });

  test('adds only people who are not there yet', () {
    final all = list.withPeople({'tess': 'Tess', 'ann': 'Ann'});
    expect(
      [for (final turn in all.turns) turn.name],
      ['Tess', 'Cave troll', 'Mako', 'Ann'],
    );
    expect(all.turns.last.userId, 'ann');
    expect(all.turns.last.id, isNotEmpty);
  });

  test('stops at fifty entries', () {
    final full = const TurnList().withPeople({
      for (var n = 0; n < 60; n++) '$n': 'Person $n',
    });
    expect(full.turns, hasLength(50));
    expect(full.isFull, isTrue);
    expect(full.withName('One more').turns, hasLength(50));
  });

  test('shuffles without losing anyone, and the turn stays where it is', () {
    final shuffled = list.shuffled(Random(1));
    expect(ids(shuffled).toSet(), {'a', 'b', 'c'});
    expect(ids(shuffled), isNot(ids(list)));
    expect(shuffled.current, troll);
    expect(shuffled.round, 2);
  });
}
