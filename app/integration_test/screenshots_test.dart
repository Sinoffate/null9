// Takes real pictures of the screens, on Windows and on Linux with X11. Set
// NULL9_NO_WINDOW_EFFECTS on a desktop without a compositor.
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screenshots/screen_camera.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/stream_windows/window_system.dart';
import 'package:null9/ui/raise_window.dart';
import 'package:screenshot/screenshot.dart';

const _appColor = Color(0xFF1E90FF);
const _coverColor = Color(0xFF32CD32);

/// Which part of [screen] has [color].
double _shareOf(ScreenPicture screen, Color color) {
  final (red, green, blue) = (
    (color.r * 255).round(),
    (color.g * 255).round(),
    (color.b * 255).round(),
  );
  final bytes = screen.pixels.bytes;
  var count = 0;
  for (var i = 0; i < bytes.length; i += 4) {
    if (bytes[i] == red && bytes[i + 1] == green && bytes[i + 2] == blue) {
      count++;
    }
  }
  return count * 4 / bytes.length;
}

/// What the test asks of Windows itself.
class _Desktop {
  static final _user = DynamicLibrary.open('user32.dll');
  static final _front = _user.lookupFunction<IntPtr Function(), int Function()>(
    'GetForegroundWindow',
  );
  static final _programOf = _user
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  static final _toFront = _user
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'SetForegroundWindow',
      );
  static final _key = _user
      .lookupFunction<
        Void Function(Uint8, Uint8, Uint32, IntPtr),
        void Function(int, int, int, int)
      >('keybd_event');

  /// The process whose window is in front.
  static int get inFront {
    final place = calloc<Uint32>();
    try {
      _programOf(_front(), place);
      return place.value;
    } finally {
      calloc.free(place);
    }
  }

  static int get window => _front();
  static bool raise(int window) => _toFront(window) != 0;

  /// Presses a key for whatever is in front, as a person would.
  static void press(int key) {
    const isUp = 2;
    _key(key, 0, 0, 0);
    _key(key, 0, isUp, 0);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;

  testWidgets('screens are taken with and without the own windows', (
    tester,
  ) async {
    final camera = ScreenCamera.forThisSystem()!;
    final windows = StreamWindows(DesktopWindows.forThisSystem());
    Future<List<ScreenPicture>> take({bool without = false}) async =>
        (await camera.take(withoutOwnWindows: without) as ScreensShot).screens;
    Future<void> wait(int seconds) async {
      for (var i = 0; i < seconds * 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            StreamWindowsLayer(windows: windows, child: child!),
        home: const ColoredBox(color: _appColor),
      ),
    );
    await raiseWindow();
    await wait(2);

    final watch = Stopwatch()..start();
    final screens = await tester.runAsync(take);
    final took = watch.elapsedMilliseconds;
    final area = areaOf(screens!);
    for (final screen in screens) {
      debugPrint('${screen.area}, scale ${screen.scale}');
    }
    debugPrint('Taken in $took ms');
    expect(screens.map((s) => _shareOf(s, _appColor)).reduce(max), isPositive);

    if (Platform.environment['NULL9_NO_WINDOW_EFFECTS'] != null) {
      await expectLater(take(without: true), throwsA(isA<OwnWindowsStay>()));
    } else {
      for (final screen in await take(without: true)) {
        expect(_shareOf(screen, _appColor), 0);
      }
      await wait(1);
      final after = await take();
      expect(
        after.map((s) => _shareOf(s, _appColor)).reduce(max),
        isPositive,
        reason: 'the window is back',
      );
    }

    final opened = await windows.openOther(
      title: 'over everything',
      isOverAll: true,
      onClosing: () {},
      builder: (context) => ColoredBox(
        color: _coverColor,
        child: Builder(
          builder: (context) {
            debugPrint('The window has ${View.of(context).physicalSize}');
            return const SizedBox.expand();
          },
        ),
      ),
    );
    await wait(2);
    final covered = await take();
    for (final screen in covered) {
      expect(
        _shareOf(screen, _coverColor),
        greaterThan(0.999),
        reason: '${screen.area} is covered',
      );
    }
    expect(areaOf(covered), area);
    windows.closeOther(opened);
    await wait(1);
    expect(
      (await take()).map((s) => _shareOf(s, _coverColor)).reduce(max),
      0,
      reason: 'it is closed again',
    );
  });

  testWidgets(
    'the window over everything gets the keyboard from another program',
    (tester) async {
      final windows = StreamWindows(DesktopWindows.forThisSystem());
      final keys = <LogicalKeyboardKey>[];
      Future<void> wait(int seconds) async {
        for (var i = 0; i < seconds * 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              StreamWindowsLayer(windows: windows, child: child!),
          home: const ColoredBox(color: _appColor),
        ),
      );
      await raiseWindow();
      await wait(1);
      final own = _Desktop.window;
      final other = await tester.runAsync(() => Process.start('notepad', []));
      addTearDown(other!.kill);
      for (var i = 0; i < 20 && _Desktop.inFront == pid; i++) {
        await wait(1);
      }
      expect(_Desktop.inFront, isNot(pid), reason: 'the other one is in front');
      // Shift, which the other program gets, as with a key for a screenshot.
      _Desktop.press(0x10);
      await wait(1);
      debugPrint(
        'Windows lets just any window to the front: '
        '${_Desktop.raise(own) && _Desktop.inFront == pid}',
      );
      if (_Desktop.inFront == pid) {
        fail(
          'This machine does not keep windows from the front, so this '
          'test would show nothing.',
        );
      }

      var isRefused = false;
      final opened = await windows.openOther(
        title: 'over everything',
        isOverAll: true,
        onClosing: () {},
        onNoInput: () => isRefused = true,
        builder: (_) => Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) keys.add(event.logicalKey);
            return KeyEventResult.handled;
          },
          child: const ColoredBox(color: _coverColor, child: SizedBox.expand()),
        ),
      );
      await wait(2);
      expect(isRefused, isFalse);
      expect(_Desktop.inFront, pid);
      const escape = 0x1B;
      _Desktop.press(escape);
      await wait(1);
      expect(keys, [LogicalKeyboardKey.escape]);
      windows.closeOther(opened);
      await wait(1);
    },
    skip: !Platform.isWindows,
  );
}
