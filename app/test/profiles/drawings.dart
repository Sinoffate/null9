import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/profiles/picture_format.dart';

/// A square of one colour, given as red, green, blue and opacity.
Uint8List plain(int side, List<int> colour) =>
    Uint8List.fromList([for (var i = 0; i < side * side; i++) ...colour]);

/// The hardest thing to pack.
Uint8List noise(int side, int seed) {
  final random = Random(seed);
  return Uint8List.fromList([
    for (var i = 0; i < side * side * 4; i++)
      i % 4 == 3 ? 255 : random.nextInt(256),
  ]);
}

const red = [255, 0, 0, 255], blue = [0, 0, 255, 255];

final Uint8List stillPicture = writeStill(plain(stillSide, red));

/// Red, then blue.
final Uint8List movingPicture = writeMoving([
  (pixels: plain(movingSide, red), milliseconds: 100),
  (pixels: plain(movingSide, blue), milliseconds: 100),
])!;

/// Pictures are read outside the time of a test, so this waits for them.
Future<void> letPicturesLoad(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
}
