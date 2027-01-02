import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/screenshots/drawing.dart';
import 'package:null9/screenshots/screen_camera.dart';
import 'package:screenshot/screenshot.dart';

/// A pattern in which every pixel depends on [seed].
Pixels picture(int width, int height, [int seed = 0]) => Pixels(
  width,
  height,
  Uint8List.fromList([
    for (var i = 0; i < width * height; i++) ...[
      i * 7 + seed,
      i * 3 + seed,
      i + seed,
      255,
    ],
  ]),
);

ScreenPicture screen(Pixels pixels, {int left = 0, int top = 0}) =>
    ScreenPicture(left: left, top: top, scale: 1, pixels: pixels);

Future<Pixels> readPng(List<int> png) async {
  final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
  return pixelsOf((await codec.getNextFrame()).image);
}

/// Waits for pictures too, which are made outside of the time that a test controls.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class FakeCamera implements ScreenCamera {
  Object? failure;
  Shot shot = ScreensShot([screen(picture(400, 300))]);

  /// Whether own windows were left out, for each picture.
  final taken = <bool>[];

  @override
  bool leavesWindowsOut = true;

  @override
  Future<Shot> take({required bool withoutOwnWindows}) async {
    taken.add(withoutOwnWindows);
    if (failure case final failure?) throw failure;
    return shot;
  }
}
