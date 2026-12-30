// Takes real pictures of the screens, on Windows and on Linux with X11. Set
// NULL9_NO_WINDOW_EFFECTS on a desktop without a compositor.
import 'dart:io';
import 'dart:math';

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
}
