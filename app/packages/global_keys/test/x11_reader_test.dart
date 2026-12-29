@TestOn('linux')
library;

import 'dart:io';

import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/polling_hotkeys.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:global_keys/src/x11_reader.dart';
import 'package:test/test.dart';

/// Needs an X11 server that nobody is using, and xdotool. CI starts one with xvfb-run. All
/// tests that press keys there are in this file, because files run at the same time.
void main() {
  final ready = Platform.environment['NULL9_TEST_X11'] == '1';

  test(
    'follows the chosen key and mouse button on a real X11 server',
    () async {
      Future<void> xdotool(List<String> arguments) async {
        final result = await Process.run('xdotool', arguments);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }

      // Xvfb resets when its last client leaves, and refuses the next one meanwhile. A real
      // desktop always has clients, so be one while the watcher restarts.
      final client = X11Reader.open();
      addTearDown(client.close);

      final watcher = PollingWatcher(X11Reader.open);
      final changes = <bool>[];
      watcher.changes.listen(changes.add);

      expect(await watcher.start(HoldKey.f9), isA<Watching>());
      await xdotool(['key', 'w']);
      expect(changes, isEmpty);
      await xdotool(['keydown', 'F9']);
      await xdotool(['key', 'w']);
      await xdotool(['keydown', 'shift']);
      expect(changes, [true]);
      await xdotool(['keyup', 'F9']);
      expect(changes, [true, false]);
      await xdotool(['keyup', 'shift']);

      changes.clear();
      expect(await watcher.start(HoldButton.back), isA<Watching>());
      await xdotool(['click', '2']);
      expect(changes, isEmpty);
      await xdotool(['mousedown', '8']);
      expect(changes, [true]);
      await xdotool(['mouseup', '8']);
      expect(changes, [true, false]);
      await watcher.stop();

      final hotkeys = PollingHotkeys(X11Reader.open);
      final presses = <String>[];
      hotkeys.presses.listen(presses.add);
      await hotkeys.start({
        'mute': const Hotkey(HoldKey.m, ctrl: true),
        'deafen': const Hotkey(HoldKey.m, ctrl: true, shift: true),
      });
      await xdotool(['key', 'm']);
      await xdotool(['key', '--delay', '60', 'alt+m']);
      expect(presses, isEmpty);
      await xdotool(['keydown', 'ctrl', 'keydown', 'm']);
      await xdotool(['keyup', 'm', 'keyup', 'ctrl']);
      expect(presses, ['mute']);
      await xdotool(['keydown', 'ctrl', 'keydown', 'shift', 'keydown', 'm']);
      await xdotool(['keyup', 'm', 'keyup', 'shift', 'keyup', 'ctrl']);
      expect(presses, ['mute', 'deafen']);
      await hotkeys.stop();
    },
    skip: ready
        ? false
        : 'set NULL9_TEST_X11=1 on an X11 server that nobody is using',
  );

  test(
    'the idle time starts again with any key',
    () async {
      Future<void> press() async {
        final result = await Process.run('xdotool', ['key', 'w']);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      // Xvfb starts again when its last client leaves.
      final client = X11Reader.open();
      addTearDown(client.close);
      await press();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final idle = (await KeySystem.x11.idleTime())!;
      expect(idle.inMilliseconds, inInclusiveRange(1400, 5000));
      await press();
      expect((await KeySystem.x11.idleTime())!.inMilliseconds, lessThan(1000));
    },
    skip: ready
        ? false
        : 'set NULL9_TEST_X11=1 on an X11 server that nobody is using',
  );
}
