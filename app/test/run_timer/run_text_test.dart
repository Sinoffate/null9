import 'package:flutter_test/flutter_test.dart';
import 'package:null9/run_timer/run_text.dart';

Duration ms(int milliseconds) => Duration(milliseconds: milliseconds);

void main() {
  test(
    'a time has minutes, seconds and tenths, and hours if it needs them',
    () {
      expect(runTime(Duration.zero), '0:00.0');
      expect(runTime(ms(9_876)), '0:09.8');
      expect(runTime(ms(751_499)), '12:31.4');
      expect(runTime(ms(3_599_999)), '59:59.9');
      expect(runTime(ms(3_723_400)), '1:02:03.4');
      expect(runTime(ms(36_000_000)), '10:00:00.0');
    },
  );

  test('a difference says ahead or behind without a color', () {
    expect(runDifference(ms(588_000), ms(586_600)), '+1.4');
    expect(runDifference(ms(252_300), ms(255_400)), '−3.1');
    expect(runDifference(ms(70_000), ms(5_000)), '+1:05.0');
  });

  test('a difference is the one between the two times that people see', () {
    // 0:10.0 and 0:09.9, although only 2 thousandths lie between them.
    expect(runDifference(ms(10_001), ms(9_999)), '+0.1');
    expect(runDifference(ms(10_099), ms(10_001)), '0.0');
  });
}
