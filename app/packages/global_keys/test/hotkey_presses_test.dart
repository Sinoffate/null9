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

  const ms = Duration(milliseconds: 1);

  test('a quick second press counts after the desktop lost a release', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(ms * 700);
      keys.activated('mute');
      time.elapse(ms * 200);
      expect(presses, ['mute', 'mute']);
    });
  });

  test('so does one that is let go before the wait is over', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(ms * 700);
      keys.activated('mute');
      time.elapse(ms * 80);
      keys.deactivated('mute');
      expect(presses, ['mute', 'mute']);
      time.elapse(const Duration(seconds: 1));
      expect(presses, ['mute', 'mute']);
    });
  });

  test('one after a long press with a lost release counts too', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(ms * 500);
      for (var i = 0; i < 10; i++) {
        keys.activated('mute');
        time.elapse(ms * 30);
      }
      time.elapse(ms * 400);
      keys.activated('mute');
      time.elapse(ms * 200);
      expect(presses, ['mute', 'mute']);
    });
  });

  test('letting go right after the first repeat is no second press', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(ms * 500);
      keys.activated('mute');
      time.elapse(ms * 25);
      keys.deactivated('mute');
      time.elapse(const Duration(seconds: 1));
      expect(presses, ['mute']);
    });
  });

  test('repeats that arrive late and together are no press', () {
    run((time, keys, presses) {
      time.elapse(const Duration(seconds: 1));
      keys.activated('mute');
      time.elapse(ms * 800);
      keys
        ..activated('mute')
        ..activated('mute')
        ..deactivated('mute');
      time.elapse(const Duration(seconds: 1));
      expect(presses, ['mute']);
    });
  });

  test('a press in doubt does not count once the screen locks or it stops', () {
    for (final end in <void Function(HotkeyPresses)>[
      (keys) => keys.lockChanged(locked: true),
      (keys) => keys.stop(),
    ]) {
      run((time, keys, presses) {
        time.elapse(const Duration(seconds: 1));
        keys.activated('mute');
        time.elapse(ms * 700);
        keys.activated('mute');
        end(keys);
        time.elapse(const Duration(seconds: 1));
        expect(presses, ['mute']);
      });
    }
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
