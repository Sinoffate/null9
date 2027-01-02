import 'package:flutter_test/flutter_test.dart';
import 'package:null9/run_timer/run.dart';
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

  test('a screen reader says a time without reading out the dots', () {
    expect(runTimeInWords(Duration.zero), '0 seconds');
    expect(runTimeInWords(ms(48_200)), '48.2 seconds');
    expect(runTimeInWords(ms(588_000)), '9 minutes 48');
    expect(runTimeInWords(ms(60_000)), '1 minute');
    expect(runTimeInWords(ms(751_499)), '12 minutes 31.4');
    expect(runTimeInWords(ms(3_723_400)), '1 hour 2 minutes 3.4');
  });

  test('a screen reader says a split with ahead or behind', () {
    expect(
      splitInWords('The long bridge', ms(588_000), ms(586_600)),
      'The long bridge, 9 minutes 48, 1.4 seconds behind',
    );
    expect(
      splitInWords('The harbor', ms(252_300), ms(255_400)),
      'The harbor, 4 minutes 12.3, 3.1 seconds ahead',
    );
    expect(
      splitInWords('The harbor', ms(252_300), ms(252_310)),
      'The harbor, 4 minutes 12.3, as fast as your best',
    );
    expect(
      splitInWords('The harbor', ms(252_300), null),
      'The harbor, 4 minutes 12.3',
    );
  });

  test('a run as a message has the time, the best one and the splits', () {
    final run = Run(
      id: 'a',
      name: 'Lantern Road',
      splits: const ['The harbor', 'The last lamp'],
      bests: [ms(255_400), ms(2_038_700)],
    );
    expect(
      runAsMessage(run, [ms(252_300), ms(2_021_900)]),
      'Lantern Road in 33:41.9\n'
      'Best before: 33:58.7\n'
      '4:12.3 (−3.1) The harbor\n'
      '33:41.9 (−16.8) The last lamp',
    );
    final plain = Run(id: 'b', name: 'Tea');
    expect(runAsMessage(plain, [ms(60_000)]), 'Tea in 1:00.0');
  });
}
