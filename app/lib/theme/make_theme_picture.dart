import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../files/image_check.dart';
import '../files/shared_picture.dart';
import '../profiles/picture_format.dart';
import 'theme_picture.dart';

/// Why a file can't become the picture of a theme. [message] is for the person.
class ThemePictureProblem implements Exception {
  const ThemePictureProblem(this.message);

  final String message;
}

/// The longest side, and the bits of each color to leave out. What is left out can't be
/// seen, because the app draws the picture much weaker. The last one always fits.
const _tries = [(1600, 2), (1600, 3), (1280, 3), (960, 3), (480, 3)];

/// Draws a picture that the person picked again, small enough for a theme. Only the pixels
/// go in, so nothing else that was in the file comes along. A picture that moves stands
/// still. [behind] shows where it is see-through.
///
/// Throws a [ThemePictureProblem] if that can't be done.
Future<ThemePicture> makeThemePicture(
  Uint8List file, {
  required ui.Color behind,
}) async {
  final facts = readImageFacts(file);
  if (facts != null && !isSafeToDecode(facts)) {
    throw const ThemePictureProblem(
      'That picture is too large. Pick a smaller one.',
    );
  }
  final ui.Image image;
  try {
    final codec = await openPicture(file, maxSide: backdropSide);
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } on Exception {
    throw const ThemePictureProblem(
      'Null9 can not use that file. Pick a PNG, JPEG, GIF or WebP picture.',
    );
  }
  try {
    for (final (side, bits) in _tries) {
      final scale = min(1, side / max(image.width, image.height));
      final width = max(1, (image.width * scale).round());
      final height = max(1, (image.height * scale).round());
      final pixels = await drawPixels(image, width, height, behind: behind);
      final picture = await _pack(pixels, width, height, bits);
      if (picture != null) return picture;
    }
  } finally {
    image.dispose();
  }
  throw StateError('The smallest picture always fits');
}

/// Null if it is too large. Apart from the rest, so that the other thread gets only this.
Future<ThemePicture?> _pack(
  Uint8List pixels,
  int width,
  int height,
  int bits,
) => Isolate.run(() {
  final png = writeBackdrop(pixels, width, height, bits: bits);
  return png.length > maxBackdropBytes ? null : ThemePicture.check(png);
});

/// The pixels of [image] in another size: red, green, blue and opacity for each, a byte
/// each. [behind] shows where it is see-through.
Future<Uint8List> drawPixels(
  ui.Image image,
  int width,
  int height, {
  required ui.Color behind,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(behind, ui.BlendMode.src)
    ..drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final drawing = recorder.endRecording();
  final small = await drawing.toImage(width, height);
  drawing.dispose();
  final data = await small.toByteData();
  small.dispose();
  return data!.buffer.asUint8List();
}
