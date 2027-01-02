import 'package:flutter_test/flutter_test.dart';
import 'package:null9/theme/half_of_day.dart';

void main() {
  HalfOfDay at(int hour, int minute, {required int day, required int night}) =>
      HalfOfDay.at(
        DateTime(2026, 12, 30, hour, minute),
        day: day * 60,
        night: night * 60,
      );

  test('starts at its own minute', () {
    expect(at(7, 59, day: 8, night: 20), HalfOfDay.night);
    expect(at(8, 0, day: 8, night: 20), HalfOfDay.day);
    expect(at(19, 59, day: 8, night: 20), HalfOfDay.day);
    expect(at(20, 0, day: 8, night: 20), HalfOfDay.night);
    expect(at(0, 0, day: 8, night: 20), HalfOfDay.night);
  });

  test('can have a night that starts after midnight', () {
    expect(at(23, 59, day: 10, night: 2), HalfOfDay.day);
    expect(at(1, 59, day: 10, night: 2), HalfOfDay.day);
    expect(at(2, 0, day: 10, night: 2), HalfOfDay.night);
    expect(at(9, 59, day: 10, night: 2), HalfOfDay.night);
  });
}
