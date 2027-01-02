import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call_battery/battery_use.dart';

/// Adds readings of (minute, percent, whether it is on a charger).
BatteryUse? _use(List<(int, int, bool)> readings) {
  final tally = BatteryTally();
  for (final (minute, percent, isPluggedIn) in readings) {
    tally.add(
      BatteryReading(
        percent: percent,
        isPluggedIn: isPluggedIn,
        at: Duration(minutes: minute),
      ),
    );
  }
  return tally.use;
}

const _all = 'The whole phone, with other apps and the screen';
const _rest = '$_all. Without the time when it was charging.';

void main() {
  for (final (name, readings, words, meaning) in [
    (
      'a call without a charger',
      [(5, 81, false), (60, 78, false), (125, 74, false)],
      'Battery: 81 to 74 % in 2 hours',
      _all,
    ),
    (
      'nothing that Android can show',
      [(0, 81, false), (15, 81, false)],
      'Battery: still 81 % after 15 minutes',
      _all,
    ),
    (
      'Android corrects itself upwards',
      [(0, 81, false), (15, 82, false)],
      'Battery: still 82 % after 15 minutes',
      _all,
    ),
    (
      'a charger at the end',
      [(0, 64, false), (80, 58, true), (120, 90, true)],
      'Battery: 64 to 58 % in 1 hour 20 minutes',
      _rest,
    ),
    (
      'a charger at the start',
      [(0, 40, true), (30, 64, false), (110, 58, false)],
      'Battery: 64 to 58 % in 1 hour 20 minutes',
      _rest,
    ),
    (
      'a charger in between',
      [(0, 80, false), (30, 75, true), (60, 90, false), (90, 86, false)],
      'Battery: 9 % lost in 1 hour',
      _rest,
    ),
    (
      'a charger in between, and nothing lost',
      [(0, 80, false), (10, 80, true), (20, 90, false), (30, 90, false)],
      'Battery: nothing lost in 20 minutes',
      _rest,
    ),
  ]) {
    test(name, () {
      final use = _use(readings)!;
      expect(use.inWords(isOver: true), words);
      expect(use.meaning, meaning);
    });
  }

  test('during the call it says "so far"', () {
    expect(
      _use([(0, 81, false), (60, 77, false)])!.inWords(isOver: false),
      'Battery so far: 81 to 77 % in 1 hour',
    );
  });

  for (final (name, readings) in [
    ('nothing yet', <(int, int, bool)>[]),
    ('less than 10 minutes', [(0, 81, false), (9, 79, false)]),
    ('on a charger all the time', [(0, 81, true), (90, 100, true)]),
    (
      'less than 10 minutes without a charger',
      [(0, 50, true), (60, 90, false), (69, 88, true), (99, 95, true)],
    ),
  ]) {
    test('says nothing: $name', () => expect(_use(readings), isNull));
  }
}
