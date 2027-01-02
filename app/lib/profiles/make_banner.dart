import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../files/image_check.dart';
import '../files/shared_picture.dart';
import 'picture_format.dart';

/// Why a file can't become a banner. [message] is for the person.
class BannerProblem implements Exception {
  const BannerProblem(this.message);

  final String message;

  static const unknown = BannerProblem(
    'Pick a PNG, JPEG or WebP picture that does not move.',
  );
  static const tooLarge = BannerProblem(
    'That picture is too large. Pick a smaller one.',
  );
}

const _shape = bannerWidth / bannerHeight;

/// The part of a picture of this [size] that a banner shows. [at] goes from 0 to 1, along
/// the side that is too long.
ui.Rect bannerPart(ui.Size size, double at) {
  final part = size.width > size.height * _shape
      ? ui.Size(size.height * _shape, size.height)
      : ui.Size(size.width, size.width / _shape);
  return ui.Rect.fromLTWH(
    (size.width - part.width) * at,
    (size.height - part.height) * at,
    part.width,
    part.height,
  );
}

/// Opens a file that the person picked, no larger than a banner needs. Throws a
/// [BannerProblem] if that can't be done.
Future<ui.Image> openForBanner(Uint8List file) async {
  final facts = readImageFacts(file);
  if (facts == null) throw BannerProblem.unknown;
  if (!isSafeToDecode(facts)) throw BannerProblem.tooLarge;
  final (width, height) = (facts.width.toDouble(), facts.height.toDouble());
  final part = bannerPart(ui.Size(width, height), 0);
  final scale = min(1, bannerWidth / part.width);
  final ui.Codec codec;
  try {
    codec = await openPicture(
      file,
      maxSide: (max(width, height) * scale).ceil(),
    );
  } on Exception {
    throw BannerProblem.unknown;
  }
  try {
    if (codec.frameCount > 1 || codec is FirstFrame) {
      throw BannerProblem.unknown;
    }
    return (await codec.getNextFrame()).image;
  } on BannerProblem {
    rethrow;
  } on Exception {
    throw BannerProblem.unknown;
  } finally {
    codec.dispose();
  }
}

/// Draws the part of [image] at [at] again as a banner, as [bannerPart] has it. Only the
/// pixels go in, so nothing else that was in the file comes along. [behind] shows where it
/// is see-through.
Future<Uint8List> makeBanner(
  ui.Image image, {
  required double at,
  required ui.Color behind,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(behind, ui.BlendMode.src)
    ..drawImageRect(
      image,
      bannerPart(ui.Size(image.width.toDouble(), image.height.toDouble()), at),
      ui.Rect.fromLTWH(0, 0, bannerWidth.toDouble(), bannerHeight.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final drawing = recorder.endRecording();
  final small = await drawing.toImage(bannerWidth, bannerHeight);
  drawing.dispose();
  final data = await small.toByteData();
  small.dispose();
  return _pack(data!.buffer.asUint8List());
}

/// Apart from the rest, so that the other thread gets only the pixels.
Future<Uint8List> _pack(Uint8List pixels) => Isolate.run(() {
  // With the last 4 bits of each color left out, anything fits.
  for (final bits in const [0, 1, 2, 3]) {
    final png = writeBackdrop(pixels, bannerWidth, bannerHeight, bits: bits);
    if (png.length <= maxBannerBytes) return png;
  }
  return writeBackdrop(pixels, bannerWidth, bannerHeight, bits: 4);
});
