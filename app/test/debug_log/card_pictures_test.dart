import 'package:flutter_test/flutter_test.dart';
import 'package:null9/debug_log/card_pictures.dart';
import 'package:null9/debug_log/debug_log.dart';

void main() {
  testWidgets('writes down what the card refused, without filling the log', (
    tester,
  ) async {
    var now = (times: 0, step: 0, code: 0);
    final entries = <String>[];
    final log = DebugLog()
      ..onAdd = (entry) => entries.add(
        entry.write(DateTime.utc(2027)).split(' ').skip(1).join(' '),
      );
    final timer = CardPictures(() => now).follow(log);
    Future<void> see(int times, int step, int code) async {
      now = (times: times, step: step, code: code);
      await tester.pump(const Duration(seconds: 10));
    }

    await see(0, 0, 0);
    expect(entries, isEmpty);

    await see(3, 2, -2147024882);
    await see(3, 2, -2147024882);
    await see(20, 2, -2147024882);
    await see(30, 2, -2147024882);
    await see(31, 5, -2005270489);
    await see(32, 99, 1);
    timer.cancel();
    expect(entries, [
      'picture refused by the card at=planes code=-2147024882 times=3\n',
      'picture refused by the card at=planes code=-2147024882 times=30\n',
      'picture refused by the card at=waiting code=-2005270489 times=31\n',
      'picture refused by the card code=1 times=32\n',
    ]);
  });
}
