import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/priority_volume.dart';

void main() {
  late PriorityVolume priority;
  setUp(() => priority = PriorityVolume()..others = 0.4);

  /// Looks once and then moves until it is done. Gives every volume on the way.
  List<double> look({required bool isHeard}) {
    priority.look(isHeard: isHeard);
    final way = <double>[];
    while (priority.isMoving) {
      priority.step();
      way.add(priority.now);
    }
    return way;
  }

  test('makes the others quieter in a few steps', () {
    expect(priority.isOn, isFalse);
    final way = look(isHeard: true);
    expect(priority.isOn, isTrue);
    expect(way.length, inInclusiveRange(2, 5));
    expect(way.last, 0.4);
  });

  test('waits for a pause, and then brings them back smoothly', () {
    look(isHeard: true);
    for (var pause = 0; pause < 3; pause++) {
      expect(look(isHeard: false), isEmpty);
    }
    final way = look(isHeard: false);
    expect(priority.isOn, isFalse);
    expect(way.length, greaterThan(5));
    var before = 0.4;
    for (final volume in way) {
      expect(volume, greaterThan(before));
      expect(volume - before, lessThan(0.1));
      before = volume;
    }
    expect(way.last, 1);
  });

  test('goes down again from where it is', () {
    look(isHeard: true);
    for (var pause = 0; pause < 4; pause++) {
      priority.look(isHeard: false);
    }
    priority.step();
    final before = priority.now;
    expect(look(isHeard: true).first, lessThan(before));
  });

  test('does nothing for someone who does not want it', () {
    priority.others = 1;
    expect(look(isHeard: true), isEmpty);
    expect(priority.isOn, isFalse);
    // Changing it while the priority speaker talks works at once.
    priority.others = 0;
    expect(priority.isOn && priority.isMoving, isTrue);
  });

  test('remembers for a moment that the others were louder', () {
    look(isHeard: true);
    expect(priority.recent, 1);
    for (var looks = 0; looks < 3; looks++) {
      look(isHeard: true);
    }
    expect(priority.recent, 0.4);
  });

  test('starts a new call with everyone at their own volume', () {
    look(isHeard: true);
    priority.reset();
    expect((priority.now, priority.recent, priority.isOn), (1, 1, false));
    expect(priority.others, 0.4);
  });
}
