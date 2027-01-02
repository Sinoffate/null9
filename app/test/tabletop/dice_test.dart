import 'package:flutter_test/flutter_test.dart';
import 'package:null9/tabletop/dice.dart';

import 'table_parts.dart';

void main() {
  test('reads a roll from the server', () {
    final roll = DiceRoll.fromJson({
      'id': 'r1',
      'user_id': 'tess',
      'rolled_at': '2026-12-30T12:00:00Z',
      'dice': '2d6-1d4+3',
      'what_for': 'climbing',
      'rolled': [
        {
          'sides': 6,
          'faces': [5, 6],
          'minus': false,
        },
        {
          'sides': 4,
          'faces': [2],
          'minus': true,
        },
      ],
      'total': 12,
      'hidden': true,
    });
    expect(roll.id, 'r1');
    expect(roll.userId, 'tess');
    expect(roll.dice, '2d6-1d4+3');
    expect(roll.whatFor, 'climbing');
    expect(roll.isHidden, isTrue);
    expect(roll.total, 12);
    expect(roll.added, 3);
    expect(roll.count, 3);
  });

  group('the words for a screen reader', () {
    test('name every die and what was added', () {
      expect(
        rollInWords(rollOf('2d6+3', [5, 6], total: 14), 'Tess'),
        'Tess rolled 14. 2d6+3: 5 and 6, plus 3',
      );
    });

    test('leave out nothing that was taken off', () {
      expect(
        rollInWords(rollOf('1d20-1', [8], sides: 20, total: 7), 'Mako'),
        'Mako rolled 7. 1d20-1: 8, minus 1',
      );
    });

    test('say what it was for and that nobody else sees it', () {
      expect(
        rollInWords(
          rollOf('1d6', [4], total: 4, whatFor: 'the lock', isHidden: true),
          'You',
        ),
        'You rolled 4 for the lock. 1d6: 4. Only you see this',
      );
    });

    test('stay short for many dice', () {
      expect(
        rollInWords(rollOf('13d6', List.filled(13, 1), total: 13), 'Tess'),
        'Tess rolled 13. 13d6',
      );
    });
  });

  group('a press on a die', () {
    for (final (before, sides, after) in [
      ('', 6, '1d6'),
      ('1d6', 6, '2d6'),
      ('d6', 6, '2d6'),
      ('2d6+3', 6, '3d6+3'),
      ('2d6+3', 20, '2d6+3+1d20'),
      ('1d20', 2, '1d20+1d2'),
      ('1d8-1d6', 6, '1d8-1d6+1d6'),
      ('2d6 + 3 climbing', 6, '3d6 + 3 climbing'),
      ('1d20 climbing', 6, '1d20+1d6 climbing'),
      ('climbing', 6, '1d6 climbing'),
      ('2D6', 6, '3d6'),
    ]) {
      test('makes "$before" to "$after"', () {
        expect(withDie(before, sides), after);
      });
    }
  });

  group('what someone writes in a channel', () {
    test('is a roll with /roll', () {
      expect(rollIn('/roll 2d6+3 climbing'), '2d6+3 climbing');
      expect(rollIn('  /ROLL  1d20 '), '1d20');
      expect(rollIn('/roll'), '');
    });

    test('is a message without it', () {
      expect(rollIn('I roll 2d6'), isNull);
      expect(rollIn('/rolling 2d6'), isNull);
      expect(rollIn('/roll 2d6\nand more'), isNull);
    });
  });
}
