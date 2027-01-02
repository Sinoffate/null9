import 'package:flutter_test/flutter_test.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/big_screen/windows_pads.dart';

void main() {
  late Map<int, XPad> there;
  late WindowsPads pads;
  late List<PadPress> heard;

  setUp(() {
    there = {};
    heard = [];
    pads = WindowsPads(ask: (number) => there[number]);
    pads.presses.listen(heard.add);
    addTearDown(pads.dispose);
  });

  test('hears buttons and the stick', () {
    there[0] = (buttons: 0, x: 0, y: 0);
    pads.open();
    expect(pads.signs.value, PadSigns.letters);
    there[0] = (buttons: 0x4000, x: 0, y: 32767);
    pads.poll();
    expect(heard, [
      (button: PadButton.up, isDown: true),
      (button: PadButton.mute, isDown: true),
    ]);
  });

  test('takes nothing that was held before it was opened', () {
    there[0] = (buttons: 0x4000, x: 0, y: 0);
    pads
      ..open()
      ..poll();
    expect(heard, isEmpty);
    there[0] = (buttons: 0, x: 0, y: 0);
    pads.poll();
    there[0] = (buttons: 0x4000, x: 0, y: 0);
    pads.poll();
    expect(heard, [(button: PadButton.mute, isDown: true)]);
  });

  test('lets go when the gamepad is gone, or Null9 is not in front', () {
    there[0] = (buttons: 0, x: 0, y: 0);
    pads.open();
    there[0] = (buttons: 0x4000, x: 0, y: 0);
    pads.poll();
    there.clear();
    pads.poll();
    expect(heard.last, (button: PadButton.mute, isDown: false));
    expect(pads.signs.value, isNull);
  });

  test('someone who only uses a gamepad is not away', () async {
    const hour = Duration(hours: 1);
    Duration? idle = hour;
    final read = Pads.withThem(() async => idle, pads);
    there[0] = (buttons: 0, x: 0, y: 0);
    pads.open();
    expect(await read(), hour);
    there[0] = (buttons: 0x4000, x: 0, y: 0);
    pads.poll();
    expect(await read(), lessThan(const Duration(minutes: 1)));
    // Where nobody can know, it stays unknown.
    idle = null;
    expect(await read(), isNull);
  });
}
