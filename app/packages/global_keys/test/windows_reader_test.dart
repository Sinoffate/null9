@TestOn('windows')
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/polling_held_keys.dart';
import 'package:global_keys/src/polling_hotkeys.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:global_keys/src/windows_reader.dart';
import 'package:test/test.dart';

/// Presses real keys, so run it on a machine that nobody is using.
void main() {
  final ready = Platform.environment['NULL9_TEST_WINDOWS_KEYS'] == '1';
  final user32 = DynamicLibrary.open('user32.dll');
  final pressKey = user32
      .lookupFunction<
        Void Function(Uint8, Uint8, Uint32, UintPtr),
        void Function(int, int, int, int)
      >('keybd_event');
  final pressMouse = user32
      .lookupFunction<
        Void Function(Uint32, Uint32, Uint32, Uint32, UintPtr),
        void Function(int, int, int, int, int)
      >('mouse_event');
  final frontWindow = user32.lookupFunction<IntPtr Function(), int Function()>(
    'GetForegroundWindow',
  );
  final windowProcess = user32
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');

  const keyUp = 2;
  const sideButtonDown = 0x80;
  const sideButtonUp = 0x100;
  const f9 = 0x78;
  const w = 0x57;
  const v = 0x56;
  const shift = 0x10;
  const m = 0x4d;
  const leftShift = 0xa0;
  const leftCtrl = 0xa2;
  const rightAlt = 0xa5;

  int frontProcess() => using((arena) {
    final id = arena<Uint32>();
    windowProcess(frontWindow(), id);
    return id.value;
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  Future<void> key(int code, {required bool down}) async {
    pressKey(code, 0, down ? 0 : keyUp, 0);
    await settle();
  }

  test(
    'follows the chosen key and mouse button while another app is in front',
    () async {
      final other = await Process.start('notepad.exe', const []);
      addTearDown(other.kill);
      for (var i = 0; i < 100 && frontProcess() != other.pid; i++) {
        await settle();
      }
      expect(frontProcess(), other.pid, reason: 'Notepad is not in front');

      final watcher = PollingWatcher(WindowsReader.open);
      final changes = <bool>[];
      watcher.changes.listen(changes.add);

      expect(await watcher.start(HoldKey.f9), isA<Watching>());
      await key(w, down: true);
      await key(w, down: false);
      expect(changes, isEmpty);
      await key(f9, down: true);
      await key(w, down: true);
      await key(w, down: false);
      await key(shift, down: true);
      expect(changes, [true]);
      await key(f9, down: false);
      expect(changes, [true, false]);
      await key(shift, down: false);

      changes.clear();
      await watcher.start(HoldKey.v);
      await key(v, down: true);
      await key(v, down: false);
      expect(changes, [true, false]);

      changes.clear();
      await watcher.start(HoldButton.back);
      pressMouse(sideButtonDown, 0, 0, 1, 0);
      await settle();
      expect(changes, [true]);
      pressMouse(sideButtonUp, 0, 0, 1, 0);
      await settle();
      expect(changes, [true, false]);

      await watcher.stop();

      final held = PollingHeldKeys(WindowsReader.open);
      final signs = <HeldSign>[];
      held.changes.listen((change) => signs.add(change.$2));
      await held.start({'whisper': HoldKey.f9});
      await settle();
      await key(f9, down: true);
      await key(f9, down: false);
      expect(signs, [HeldSign.down, HeldSign.up]);
      await held.stop();

      final hotkeys = PollingHotkeys(WindowsReader.open);
      final presses = <String>[];
      hotkeys.presses.listen(presses.add);
      await hotkeys.start({
        'mute': const Hotkey(HoldKey.m, ctrl: true),
        'deafen': const Hotkey(HoldKey.m, ctrl: true, shift: true),
        'leave': const Hotkey(HoldKey.m, ctrl: true, alt: true),
      });
      await key(m, down: true);
      await key(m, down: false);
      expect(presses, isEmpty);
      await key(leftCtrl, down: true);
      await key(m, down: true);
      await key(m, down: false);
      expect(presses, ['mute']);
      await key(leftShift, down: true);
      await key(m, down: true);
      await key(m, down: false);
      await key(leftShift, down: false);
      expect(presses, ['mute', 'deafen']);
      // AltGr is the right Alt key with a left Ctrl.
      await key(rightAlt, down: true);
      await key(m, down: true);
      await key(m, down: false);
      await key(rightAlt, down: false);
      await key(leftCtrl, down: false);
      expect(presses, ['mute', 'deafen']);
      await hotkeys.stop();

      expect(frontProcess(), other.pid, reason: 'Notepad lost its place');
    },
    skip: ready
        ? false
        : 'set NULL9_TEST_WINDOWS_KEYS=1 on a machine that nobody is using',
  );
}
