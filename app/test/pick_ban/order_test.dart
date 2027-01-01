import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pick_ban/order.dart';

const ban = OrderStep(StepKind.ban, isFirstTeam: true);
const otherBan = OrderStep(StepKind.ban, isFirstTeam: false);
const pick = OrderStep(StepKind.pick, isFirstTeam: true);
const otherPick = OrderStep(StepKind.pick, isFirstTeam: false);

void main() {
  group('the ready orders', () {
    test('with seven names are those of the drawing', () {
      expect(
        PlayOrder.ready(1, names: 7).inWords,
        '6 bans in turn, and the last one.',
      );
      expect(
        PlayOrder.ready(3, names: 7).inWords,
        'Ban, ban, pick, pick, ban, ban, and the last one.',
      );
      expect(
        PlayOrder.ready(5, names: 7).inWords,
        'Ban, ban, 4 picks in turn, and the last one.',
      );
    });

    test('have more bans at the start for more names', () {
      expect(
        PlayOrder.ready(3, names: 9).inWords,
        '4 bans in turn, pick, pick, ban, ban, and the last one.',
      );
    });

    for (final maps in readyMaps) {
      test('for $maps use up every name, in turn', () {
        for (final names in [7, 8, 31, 200]) {
          final order = PlayOrder.ready(maps, names: names);
          expect(order.problemWith(names), isNull);
          expect(order.maps, maps);
          expect(order.steps.first.isFirstTeam, isTrue);
          for (var at = 1; at < order.steps.length; at++) {
            expect(
              order.steps[at].isFirstTeam,
              !order.steps[at - 1].isFirstTeam,
            );
          }
        }
      });
    }

    test('one map also works with two names', () {
      expect(PlayOrder.ready(1, names: 2).inWords, 'Ban, and the last one.');
      expect(PlayOrder.ready(1, names: 2).problemWith(2), isNull);
    });
  });

  group('what is missing', () {
    test('too few names', () {
      final problem = PlayOrder.ready(3, names: 5).problemWith(5)!;
      expect(problem.what, '3 maps with this order need 7 names. There are 5.');
      expect(
        problem.help,
        'Add two, or leave out bans under “Change the order”.',
      );
    });

    test('too many names for an order that someone changed', () {
      final problem = PlayOrder.ready(1, names: 3).problemWith(4)!;
      expect(problem.what, '1 map with this order needs 3 names. There are 4.');
      expect(
        problem.help,
        'Leave out one, or add a ban under “Change the order”.',
      );
    });

    test('no names at all', () {
      expect(
        PlayOrder.ready(1, names: 0).problemWith(0)!.what,
        'There are no names yet.',
      );
    });

    test('nothing to play', () {
      const order = PlayOrder([ban, otherBan], hasLast: false);
      expect(order.problemWith(7)!.what, 'Nothing is picked in this order.');
      expect(const PlayOrder([], hasLast: true).problemWith(1), isNotNull);
    });

    test('without the last one, names can be left over', () {
      const order = PlayOrder([ban, otherPick], hasLast: false);
      expect(order.problemWith(7), isNull);
      expect(order.problemWith(2), isNull);
      expect(
        order.problemWith(1)!.what,
        '1 map with this order needs 2 names. There is 1.',
      );
    });
  });

  group('changing it', () {
    const order = PlayOrder([ban, otherBan, pick], hasLast: true);

    test('a new step is a ban for whoever is next', () {
      expect(order.add().steps, [ban, otherBan, pick, otherBan]);
      expect(const PlayOrder([], hasLast: true).add().steps, [ban]);
    });

    test('the team of the first step is always the one that begins', () {
      expect(order.removeAt(0).steps, [ban, otherPick]);
      expect(order.move(2, 1).steps, [ban, pick, otherBan]);
      expect(order.move(1, 0).steps, [ban, otherBan, otherPick]);
      expect(order.turnTeam(0).steps, [ban, ban, otherPick]);
    });

    test('a step can become a pick or a ban', () {
      expect(order.turnKind(1).steps, [ban, otherPick, pick]);
      expect(order.turnKind(2).steps, [ban, otherBan, ban]);
    });

    test('the last one can be left out', () {
      expect(order.withLast(false).maps, 1);
      expect(order.withLast(false).inWords, 'Ban, ban, pick.');
    });
  });

  test('is sent the way that the server reads it', () {
    expect(const PlayOrder([ban, otherPick], hasLast: true).toJson(), [
      {'what': 'ban', 'team': 'begins'},
      {'what': 'pick', 'team': 'follows'},
    ]);
  });

  test('bans of one team after each other are not "in turn"', () {
    expect(
      const PlayOrder([ban, ban, ban], hasLast: true).inWords,
      '3 bans, and the last one.',
    );
  });
}
