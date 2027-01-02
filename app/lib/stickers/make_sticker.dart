import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../files/file_list.dart' show sizeText;
import '../files/image_check.dart';
import '../profiles/make_picture.dart' show PictureProblem;
import '../profiles/picture_format.dart';
import 'sticker_plan.dart';

/// What moves is smaller, because there are many pictures in it.
const movingStickerSide = 192;

/// The longest side that the picture is drawn with while someone cuts it, and to make a sticker
/// that stands still.
const _workSide = 2048;

/// Every frame is as large as the first while the file is read. That is about 1080p.
const _maxMovingPixels = 2100000;
const _maxFrames = 600;

/// A picture that someone makes a sticker from.
class StickerSource {
  StickerSource._(this._file, this._format, this.first, this._moves, this.size);

  final Uint8List _file;
  final ImageFormat _format;

  /// The first frame, perhaps smaller than in the file.
  final ui.Image first;
  final bool _moves;

  /// How large the picture is in its file.
  final ui.Size size;

  /// Opens a file, which is untrusted. Throws a [PictureProblem].
  static Future<StickerSource> open(Uint8List file) async {
    final facts = readImageFacts(file);
    if (facts == null) throw PictureProblem.unknown;
    if (!isSafeToDecode(facts)) throw PictureProblem.tooLarge;
    try {
      final (codec, size) = await _codec(file, facts.format);
      try {
        final count = codec.frameCount;
        if (count > _maxFrames) throw PictureProblem.tooLong;
        if (count > 1 && size.width * size.height > _maxMovingPixels) {
          throw PictureProblem.tooLarge;
        }
        final first = (await codec.getNextFrame()).image;
        return StickerSource._(file, facts.format, first, count > 1, size);
      } finally {
        codec.dispose();
      }
    } on PictureProblem {
      rethrow;
    } on Exception {
      throw PictureProblem.unknown;
    }
  }

  static Future<(ui.Codec, ui.Size)> _codec(
    Uint8List file,
    ImageFormat format,
  ) async {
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
    final scale = min(1, _workSide / max(width, height));
    // The codec goes on using the descriptor, so it can't be disposed of here.
    final codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (width * scale).round()),
      targetHeight: max(1, (height * scale).round()),
    );
    return (codec, ui.Size(width.toDouble(), height.toDouble()));
  }

  /// Draws the sticker again from the pixels, so that nothing else that was in the file, and
  /// nothing outside of the cut, comes along. Throws a [PictureProblem].
  Future<Uint8List> make(StickerPlan plan) async {
    final List<Frame> frames;
    final layout = plan.layout(
      (_moves ? movingStickerSide : stickerSide).toDouble(),
    );
    final (width, height) = layout.pixels;
    try {
      frames = _moves
          ? await _all(layout)
          : [(pixels: await _draw(first, layout), milliseconds: 0)];
    } on PictureProblem {
      rethrow;
    } on Exception {
      throw PictureProblem.unknown;
    }
    // Packing takes a while, so the app must not wait for it.
    final made = await Isolate.run(() => writeSticker(frames, width, height));
    if (made.length > maxStickerBytes) throw StickerTooLarge(made.length);
    return made;
  }

  Future<List<Frame>> _all(StickerLayout layout) async {
    final (codec, _) = await _codec(_file, _format);
    try {
      final frames = <Frame>[];
      for (var i = 0; i < codec.frameCount; i++) {
        final frame = await codec.getNextFrame();
        final pixels = await _draw(frame.image, layout);
        frame.image.dispose();
        final time = frame.duration.inMilliseconds;
        // Files that give no useful time move at ten frames a second everywhere.
        frames.add((pixels: pixels, milliseconds: time <= 10 ? 100 : time));
      }
      return frames;
    } finally {
      codec.dispose();
    }
  }

  Future<Uint8List> _draw(ui.Image frame, StickerLayout layout) async {
    final (width, height) = layout.pixels;
    final recorder = ui.PictureRecorder();
    layout.paint(ui.Canvas(recorder), frame, size);
    final drawing = recorder.endRecording();
    final image = await drawing.toImage(width, height);
    drawing.dispose();
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    image.dispose();
    if (data == null) throw PictureProblem.unknown;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  void dispose() => first.dispose();
}

/// A moving sticker that is too large however it is written.
class StickerTooLarge extends PictureProblem {
  StickerTooLarge(int bytes)
    : super(
        'It has ${sizeText(bytes)}, and a sticker can have '
        '${sizeText(maxStickerBytes)}. A shorter moving picture or a smaller cut helps.',
      );
}
