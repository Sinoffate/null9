import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'file_source.dart';
import 'image_check.dart';

/// A shared file that can't be shown as a picture.
class NotAPicture implements Exception {
  const NotAPicture();
}

/// Loads a shared file and draws it as a picture, once it has proved to be a safe one.
/// The file is untrusted.
@immutable
class SharedPicture extends ImageProvider<SharedPicture> {
  const SharedPicture(this.api, this.fileId, {required this.maxSide});

  final FileSource api;
  final String fileId;

  /// The longest side to draw it with, in the screen's own pixels.
  final int maxSide;

  /// How many frames those have that turned out to move, by where they came from.
  static final _moving = Expando<Map<String, int>>();

  /// Whether this one moves. Known once it has been on screen.
  bool get isMoving => frames > 1;

  /// How many frames it has, as far as that is known.
  int get frames => _moving[api]?[fileId] ?? 1;

  @protected
  Future<Uint8List> read() => api.readFile(fileId, limit: maxImageBytes);

  @override
  Future<SharedPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    SharedPicture key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(), scale: 1);

  Future<ui.Codec> _load() async {
    try {
      final codec = await openPicture(await read(), maxSide: maxSide);
      if (codec.frameCount > 1) {
        (_moving[api] ??= {})[fileId] = codec.frameCount;
      }
      return codec;
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SharedPicture &&
      other.runtimeType == runtimeType &&
      identical(other.api, api) &&
      other.fileId == fileId &&
      other.maxSide == maxSide;

  @override
  int get hashCode => Object.hash(identityHashCode(api), fileId, maxSide);
}

/// The most pixels in a picture that moves, because every frame is as large as the
/// first. That is about 1080p.
const _maxMovingPixels = 2100000;

/// Opens a picture that is no larger than [maxSide]. Throws [NotAPicture] when it is
/// damaged, too large, or something else.
Future<ui.Codec> openPicture(Uint8List bytes, {required int maxSide}) async {
  final facts = readImageFacts(bytes);
  if (facts == null || !isSafeToDecode(facts)) throw const NotAPicture();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    // The decoder reads the file in its own way, so ask it too.
    final (width, height) = (descriptor.width, descriptor.height);
    if (!isSafeToDecode((format: facts.format, width: width, height: height))) {
      descriptor.dispose();
      throw const NotAPicture();
    }
    final scale = min(1, maxSide / max(width, height));
    // The codec goes on using the descriptor, so it can't be disposed of here.
    final codec = await descriptor.instantiateCodec(
      targetWidth: max(1, (width * scale).round()),
      targetHeight: max(1, (height * scale).round()),
    );
    if (codec.frameCount == 1) return codec;
    return width * height > _maxMovingPixels
        ? FirstFrame(codec)
        : _Paced(codec);
  } on NotAPicture {
    rethrow;
  } on Exception {
    throw const NotAPicture();
  } finally {
    buffer.dispose();
  }
}

/// Holds a moving picture still.
class FirstFrame implements ui.Codec {
  FirstFrame(this._codec);

  final ui.Codec _codec;

  @override
  int get frameCount => 1;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() => _codec.getNextFrame();

  @override
  void dispose() => _codec.dispose();
}

/// Gives a frame that names no useful time as long as it has everywhere else. Without that, it
/// would be gone at once and the picture would keep the processor busy.
class _Paced implements ui.Codec {
  _Paced(this._codec);

  final ui.Codec _codec;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final frame = await _codec.getNextFrame();
    return frame.duration.inMilliseconds > 10 ? frame : _PacedFrame(frame);
  }

  @override
  void dispose() => _codec.dispose();
}

class _PacedFrame implements ui.FrameInfo {
  _PacedFrame(this._frame);

  final ui.FrameInfo _frame;

  @override
  Duration get duration => const Duration(milliseconds: 100);

  @override
  ui.Image get image => _frame.image;
}
