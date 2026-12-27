import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../files/image_check.dart';
import 'picture_format.dart';

/// Why a file can't become a profile picture. [message] is for the person.
class PictureProblem implements Exception {
  const PictureProblem(this.message);

  final String message;

  static const unknown = PictureProblem(
    'Null9 can not use that file. Pick a PNG, JPEG, GIF or WebP picture.',
  );
  static const tooLarge = PictureProblem(
    'That picture is too large. Pick a smaller one.',
  );
  static const tooLong = PictureProblem(
    'That animation is too long. Pick one with fewer than 600 frames.',
  );
}

/// Every frame is as large as the first while the file is read. That is about 1080p.
const _maxMovingPixels = 2100000;
const _maxPickedFrames = 600;

/// Draws the middle of any picture again as a square profile picture, still or moving.
/// Only the pixels go in, so nothing else that was in the file comes along.
///
/// Throws a [PictureProblem] if that can't be done.
Future<Uint8List> makePicture(Uint8List file) async {
  final facts = readImageFacts(file);
  if (facts == null) throw PictureProblem.unknown;
  if (!isSafeToDecode(facts)) throw PictureProblem.tooLarge;
  final List<Frame> frames;
  try {
    frames = await _read(file, facts.format);
  } on PictureProblem {
    rethrow;
  } on Exception {
    throw PictureProblem.unknown;
  }
  final isMoving = frames.length > 1;
  // Packing takes a while, so the app must not wait for it.
  final made = await Isolate.run(
    () => isMoving ? writeMoving(frames) : writeStill(frames.single.pixels),
  );
  if (made != null) return made;
  // It has several frames, but they all look the same.
  final still = await _read(file, facts.format, onlyFirst: true);
  return Isolate.run(() => writeStill(still.single.pixels));
}

Future<List<Frame>> _read(
  Uint8List file,
  ImageFormat format, {
  bool onlyFirst = false,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(file);
  final ui.ImageDescriptor descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
  } finally {
    buffer.dispose();
  }
  final (width, height) = (descriptor.width, descriptor.height);
  // The decoder reads the file in its own way, so ask it too.
  if (!isSafeToDecode((format: format, width: width, height: height))) {
    descriptor.dispose();
    throw PictureProblem.tooLarge;
  }
  // A large photo is read small at once. Pictures that move ignore this.
  final scale = min(1, stillSide / min(width, height));
  // The codec goes on using the descriptor, so it can't be disposed of here.
  final codec = await descriptor.instantiateCodec(
    targetWidth: max(1, (width * scale).round()),
    targetHeight: max(1, (height * scale).round()),
  );
  try {
    final count = onlyFirst ? 1 : codec.frameCount;
    if (count > _maxPickedFrames) throw PictureProblem.tooLong;
    if (count > 1 && width * height > _maxMovingPixels) {
      throw PictureProblem.tooLarge;
    }
    final side = count > 1 ? movingSide : stillSide;
    return [
      for (var i = 0; i < count; i++)
        await _square(await codec.getNextFrame(), side),
    ];
  } finally {
    codec.dispose();
  }
}

/// The middle of a frame, [side] pixels wide and high.
Future<Frame> _square(ui.FrameInfo frame, int side) async {
  final source = frame.image;
  final from = min(source.width, source.height).toDouble();
  final to = side.toDouble();
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    source,
    ui.Rect.fromLTWH(
      (source.width - from) / 2,
      (source.height - from) / 2,
      from,
      from,
    ),
    ui.Rect.fromLTWH(0, 0, to, to),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final drawing = recorder.endRecording();
  final image = await drawing.toImage(side, side);
  drawing.dispose();
  source.dispose();
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  image.dispose();
  if (data == null) throw PictureProblem.unknown;
  final time = frame.duration.inMilliseconds;
  return (
    pixels: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    // Files that give no useful time move at ten frames a second everywhere.
    milliseconds: time <= 10 ? 100 : time,
  );
}
