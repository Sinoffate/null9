import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../api/null9_api.dart';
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

  final Null9Api api;
  final String fileId;

  /// The longest side to draw it with, in the screen's own pixels.
  final int maxSide;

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
      final bytes = await api.readFile(fileId, limit: maxImageBytes);
      return await openPicture(bytes, maxSide: maxSide);
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SharedPicture &&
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
    return codec.frameCount > 1 && width * height > _maxMovingPixels
        ? _FirstFrame(codec)
        : codec;
  } on NotAPicture {
    rethrow;
  } on Exception {
    throw const NotAPicture();
  } finally {
    buffer.dispose();
  }
}

/// Holds a moving picture still.
class _FirstFrame implements ui.Codec {
  _FirstFrame(this._codec);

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
