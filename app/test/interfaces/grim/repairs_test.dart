import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/grim/grim_state.dart';
import 'package:null9/interfaces/grim/repairs.dart';

/// How far each pipe on the way through has to be turned.
const bloodWay = [(0, 0), (1, 0), (5, 2), (6, 0), (10, 2), (11, 0)];

void main() {
  // Every game has to work out, whatever the dice say.
  final manyDice = [for (var seed = 0; seed < 200; seed++) Random(seed)];

  test('Every part has a repair, which does not begin finished', () {
    for (final module in GrimModule.values) {
      for (final random in manyDice) {
        expect(Repair.of(module, random, isStill: false).isDone, isFalse);
      }
    }
  });

  test('The organ wants its tune, and plays it again after a wrong pipe', () {
    for (final random in manyDice) {
      final organ = OrganTune(random)
        ..listen()
        ..press(0);
      expect(organ.isPlaying, isTrue, reason: 'nobody can press too early');
      for (var n = 1; n < 4; n++) {
        expect(organ.tune[n], isNot(organ.tune[n - 1]));
      }
      organ
        ..yourTurn()
        ..press(organ.tune[0]);
      expect(organ.press((organ.tune[1] + 1) % OrganTune.pipes), isFalse);
      expect(organ.isPlaying, isTrue);
      organ
        ..listen()
        ..yourTurn();
      organ.tune.forEach(organ.press);
      expect(organ.isDone, isTrue);
    }
  });

  test('Blood can always be made to flow through the pipes', () {
    for (final random in manyDice) {
      final pipes = BloodPipes(random);
      for (final (at, turns) in bloodWay) {
        while (!pipes.isDone && pipes.turns[at] % 4 != turns) {
          pipes.turn(at);
        }
      }
      expect(pipes.isDone, isTrue);
      expect(pipes.wet, containsAll([0, 11]));
    }
  });

  test('Six rats end the hunt, and the duck costs one', () {
    for (final random in manyDice) {
      final hunt = RatHunt(random, isStill: false)..bonk(0);
      expect(hunt.note, contains('duck'));
      for (var n = 0; n < RatHunt.rats; n++) {
        expect(hunt.isDone, isFalse);
        expect(hunt.rat, isNot(hunt.duck));
        hunt
          ..hop()
          ..bonk(hunt.rat);
      }
      expect(hunt.isDone, isTrue);
    }
  });

  test('The valve wants the green three times', () {
    final valve = PressureValve()..turn(0);
    expect(valve.turned, 0);
    for (var n = 1; n <= 3; n++) {
      final (from, to) = valve.green;
      valve.turn((from + to) / 2);
      expect(valve.turned, n);
    }
    expect(valve.isDone, isTrue);
  });

  test('A cord fits only the socket with its sign', () {
    for (final random in manyDice) {
      final box = FuseBox(random)..plugInto(FuseSign.eye);
      expect(box.connected, isEmpty);
      box
        ..take(FuseSign.moon)
        ..plugInto(FuseSign.eye);
      expect(box.connected, isEmpty);
      for (final sign in box.sockets) {
        box
          ..take(sign)
          ..plugInto(sign);
      }
      expect(box.isDone, isTrue);
    }
  });

  group('Breaking', () {
    GrimState wholeEngine() => GrimState()
      ..shown.addAll({for (final module in GrimModule.values) module: module});
    late GrimState state;
    setUp(() => state = wholeEngine());

    test('By itself never more than three, and nothing with a blessing', () {
      for (var n = 0; n < 9; n++) {
        state.wearDown();
      }
      expect(state.broken, hasLength(3));
      state = wholeEngine();
      state
        ..flick(grimSwitches.firstWhere((one) => one.name == 'Blessing'))
        ..wearDown();
      expect(state.broken, isEmpty);
    });

    test('Sabotage breaks one each time, also with a blessing', () {
      final sabotage = grimSwitches.firstWhere((one) => one.name == 'Sabotage');
      state.flick(grimSwitches.firstWhere((one) => one.name == 'Blessing'));
      for (var n = 1; n <= 5; n++) {
        state.flick(sabotage);
        expect(state.broken, hasLength(n));
      }
      state.flick(sabotage);
      expect(state.lines.first, 'There is nothing left to break.');
    });

    test('Only what is on screen breaks', () {
      state.shown.removeWhere((_, module) => module != GrimModule.organ);
      state
        ..wearDown()
        ..wearDown();
      expect(state.broken, {GrimModule.organ});
    });

    test('Mending leaves tape behind', () {
      state
        ..wearDown()
        ..mend(state.broken.single);
      expect(state.broken, isEmpty);
      expect(GrimModule.values.map(state.patchesOn).reduce((a, b) => a + b), 1);
    });

    test('The first comes after minutes, the next ones now and then', () {
      const step = Duration(seconds: 10);
      var waited = Duration.zero;
      while (state.broken.isEmpty) {
        state.passTime(step);
        waited += step;
      }
      expect(waited, GrimState.firstTrouble);
      waited = Duration.zero;
      while (state.broken.length < 2) {
        state.passTime(step);
        waited += step;
      }
      expect(waited, GrimState.nextTrouble);
    });
  });
}
