import 'package:fake_async/fake_async.dart';
import 'package:global_keys/src/hotkey_presses.dart';
import 'package:test/test.dart';

void main() {
  void run(
    void Function(FakeAsync time, HotkeyPresses keys, List<String> presses)
    body,
  ) => fakeAsync((time) {
    final presses = <String>[];
    final keys = HotkeyPresses(presses.add, now: () => time.elapsed)..begin();
    body(time, keys, presses);
  });

  test('a held key is one press, also with the slowest key repeat', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(const Duration(seconds: 2));
      for (var i = 0; i < 100; i++) {
        keys.activated('mute');
        time.elapse(const Duration(milliseconds: 100));
      }
      expect(presses, ['mute']);
    });
  });

  test('works again after the desktop lost a release', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(const Duration(seconds: 3));
      keys.activated('mute');
      expect(presses, ['mute', 'mute']);
    });
  });

  test('one hotkey does not hold up another', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys
        ..activated('mute')
        ..activated('leave');
      expect(presses, ['mute', 'leave']);
    });
  });
}
