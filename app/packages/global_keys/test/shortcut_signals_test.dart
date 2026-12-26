import 'package:fake_async/fake_async.dart';
import 'package:global_keys/src/hold_watcher.dart';
import 'package:global_keys/src/shortcut_signals.dart';
import 'package:test/test.dart';

void main() {
  late HeldState state;
  late List<bool> changes;

  ShortcutSignals signals({Duration? limit}) {
    state = HeldState();
    changes = [];
    state.changes.listen(changes.add);
    return ShortcutSignals(state, silenceLimit: limit);
  }

  test('repeated signals while the key is held are one press', () {
    final s = signals()
      ..activated()
      ..activated()
      ..activated();
    expect(changes, [true]);
    s.deactivated();
    expect(changes, [true, false]);
  });

  test('a second release changes nothing', () {
    signals()
      ..activated()
      ..deactivated()
      ..deactivated();
    expect(changes, [true, false]);
  });

  test('closes by itself when the desktop loses the release', () {
    fakeAsync((async) {
      signals(limit: const Duration(seconds: 10)).activated();
      async.elapse(const Duration(seconds: 9));
      expect(state.isHeld, isTrue);
      async.elapse(const Duration(seconds: 1));
      expect(state.isHeld, isFalse);
    });
  });

  test('stays open for as long as the desktop repeats the signal', () {
    fakeAsync((async) {
      final s = signals(limit: const Duration(seconds: 10));
      for (var i = 0; i < 100; i++) {
        s.activated();
        async.elapse(const Duration(seconds: 1));
      }
      expect(changes, [true]);
      s.deactivated();
      async.elapse(const Duration(minutes: 1));
      expect(changes, [true, false]);
    });
  });

  test('an old limit does not end a new press', () {
    fakeAsync((async) {
      final s = signals(limit: const Duration(seconds: 10))
        ..activated()
        ..deactivated();
      async.elapse(const Duration(seconds: 5));
      s.activated();
      async.elapse(const Duration(seconds: 6));
      expect(state.isHeld, isTrue);
    });
  });

  test('locking the screen closes, and nothing opens until it is unlocked', () {
    final s = signals()
      ..activated()
      ..lockChanged(locked: true)
      ..activated();
    expect(changes, [true, false]);
    s
      ..lockChanged(locked: false)
      ..activated();
    expect(changes, [true, false, true]);
  });
}
