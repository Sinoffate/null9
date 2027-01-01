import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pick_ban/order.dart';
import 'package:null9/pick_ban/pick_ban.dart';
import 'package:null9/pick_ban/pick_ban_words.dart';

import 'games.dart';

void main() {
  PickBanWords words(PickBan game, {String me = 'ann'}) =>
      PickBanWords(game, me: me, nameOf: nameOf);

  group('reading it', () {
    test('takes everything that the server says', () {
      final game = gameWith(looksAt: 2);
      expect(game.names, names);
      expect(game.step!.kind, StepKind.pick);
      expect(game.step!.team, 1);
      expect(game.teams[1].decides, 'ann');
      expect(game.secondsLeft, 18);
      expect(game.looksAt, 2);
      expect(game.end, isNull);
      expect(game.isTaken(3), isTrue);
      expect(game.isTaken(2), isFalse);
    });

    test('leaves another kind of round, or what makes no sense, alone', () {
      Object? read(Map<String, Object?> change) =>
          PickBan.fromJson({...gameJson(), ...change});
      expect(read({}), isNotNull);
      expect(read({'kind': 'ready_check'}), isNull);
      expect(read({'current': 6}), isNull);
      expect(read({'looks_at': 7}), isNull);
      expect(read({'last': -1}), isNull);
      expect(read({'teams': <Object?>[]}), isNull);
      expect(read({'names': 3}), isNull);
      expect(
        read({
          'steps': [
            {'what': 'veto', 'team': 0, 'name': null, 'by': null},
          ],
          'current': 0,
        }),
        isNull,
      );
      expect(
        read({
          'steps': [
            {'what': 'ban', 'team': 2, 'name': null, 'by': null},
          ],
          'current': 0,
        }),
        isNull,
      );
    });

    test('the maps are the picks in their order, and the last one', () {
      expect(
        [for (final map in finished.maps) (names[map.name], map.team)],
        [('Glassworks', 0), ('Cold Storage', 1), ('Monastery', null)],
      );
      expect(finished.end, PickBanEnd.finished);
    });
  });

  group('the time', () {
    test('goes on by itself', () {
      expect(gameWith().after(const Duration(seconds: 5)).secondsLeft, 13);
      expect(gameWith().after(const Duration(minutes: 1)).secondsLeft, 0);
    });

    test('starts once the coin has landed', () {
      final game = gameWith(chosen: const [], startsIn: 5, secondsLeft: 30);
      final soon = game.after(const Duration(seconds: 3));
      expect((soon.startsIn, soon.secondsLeft), (2, 30));
      final later = game.after(const Duration(seconds: 7));
      expect((later.startsIn, later.secondsLeft), (0, 28));
    });

    test('stands still while it waits for someone', () {
      final game = gameWith(waits: 50, freeIn: 50);
      final later = game.after(const Duration(seconds: 8));
      expect((later.waits, later.secondsLeft), (42, 18));
      expect(later.teams[1].freeIn, 42);
      expect(game.after(const Duration(minutes: 2)).teams[1].freeIn, 0);
    });
  });

  group('the words', () {
    test('for whoever decides', () {
      final it = words(gameWith());
      expect(it.isMyTurn, isTrue);
      expect(it.sign, 'Your turn');
      expect(it.title, 'Your turn. Pick a map');
      expect(it.detail, isNull);
      expect(it.spokenTurn, 'Your turn. Pick a map, 18 seconds');
    });

    test('for a teammate, who sees what is looked at', () {
      final it = words(gameWith(looksAt: 2), me: 'orrin');
      expect(it.isMyTurn, isFalse);
      expect(it.sign, 'Team 2 picks');
      expect(it.title, 'Team 2 picks a map');
      expect(
        it.detail,
        'Ann decides for your team, and looks at Cold Storage.',
      );
      expect(
        words(gameWith(), me: 'orrin').detail,
        'Ann decides for your team.',
      );
    });

    test('for the other team, and who watches', () {
      expect(words(gameWith(), me: 'mako').detail, 'Your team bans next.');
      expect(
        words(gameWith(), me: 'kit').detail,
        'You can watch, but not choose.',
      );
      // Nothing is next for the team after its last step.
      expect(
        words(gameWith(chosen: const [3, 6, 1, 2, 0]), me: 'mako').detail,
        isNull,
      );
    });

    test('while the coin is in the air', () {
      final it = words(gameWith(chosen: const [], startsIn: 5));
      expect(it.isMyTurn, isFalse);
      expect(it.title, 'Team 1 begins');
      expect(it.detail, 'The first ban starts in 5 seconds.');
      expect(
        words(gameWith(chosen: const [], startsIn: 1)).detail,
        'The first ban starts in 1 second.',
      );
    });

    test('while whoever decides is gone', () {
      final it = words(gameWith(waits: 42, freeIn: 42), me: 'orrin');
      expect(it.title, 'Ann is gone');
      expect(
        it.detail,
        'It waits for another 0:42. Then someone from Team 2 can decide, '
        'with the full time.',
      );
      expect(it.mayTakeOver, isFalse);
      expect(it.isGone, isTrue);
      final free = words(gameWith(freeIn: 0), me: 'orrin');
      expect(free.detail, 'Someone from Team 2 can decide now.');
      expect(free.mayTakeOver, isTrue);
      expect(words(gameWith(freeIn: 0), me: 'mako').mayTakeOver, isFalse);
    });

    test('for chance', () {
      expect(words(gameWith()).byChance, isNull);
      expect(
        words(gameWith(byChance: const {2})).byChance,
        'Time was up. The server picked Glassworks by chance.',
      );
    });

    test('for what was chosen last', () {
      expect(words(gameWith()).lastChoice, 'Team 1 picked Glassworks');
      expect(
        words(gameWith(chosen: const [3])).lastChoice,
        'Team 1 banned Viaduct',
      );
      expect(words(gameWith(chosen: const [])).lastChoice, isNull);
    });

    test('under each name', () {
      final it = words(finished);
      expect(it.under(3), 'Banned by Team 1');
      expect(it.under(2), 'Map 2, picked by Team 2');
      expect(it.under(4), 'Map 3, the last one');
      expect(words(gameWith()).under(0), isNull);
      expect(
        words(gameWith(byChance: const {0})).under(3),
        'Banned by chance for Team 1',
      );
    });

    test('at the end', () {
      expect(words(finished).title, 'These are your maps');
      expect(
        words(finished).message,
        'Pick and ban\n'
        '1. Glassworks (Team 1 picked it)\n'
        '2. Cold Storage (Team 2 picked it)\n'
        '3. Monastery (the last one)',
      );
      expect(
        words(gameWith(ended: 'stopped', endedBy: 'mako')).title,
        'Mako ended pick and ban',
      );
      expect(words(gameWith(ended: 'stopped')).title, 'Pick and ban ended');
    });

    test('minutes and seconds', () {
      expect(shortTime(18), '0:18');
      expect(shortTime(125), '2:05');
    });
  });
}
