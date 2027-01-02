import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../api/null9_api.dart';
import '../files/shared_picture.dart';
import '../profiles/picture_format.dart';
import '../theme/make_theme_picture.dart';
import '../theme/theme_picture.dart';

/// The largest picture in a preview, in pixels.
const maxLinkPictureWidth = 420;
const maxLinkPictureHeight = 240;

/// In bytes. The same as on the server.
const maxLinkPictureBytes = 320 * 1000;

/// Smaller ones are there to count visitors, or are signs of a few pixels.
const _smallest = 32;

/// Draws a picture from a page again, small. Only the pixels go in, so nothing else that was
/// in the file comes along. Null if it is damaged, too large, too small or something else.
Future<Uint8List?> makeLinkPicture(Uint8List file) async {
  final ui.Image image;
  try {
    final codec = await openPicture(file, maxSide: 2 * maxLinkPictureWidth);
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } on Exception {
    return null;
  }
  try {
    if (min(image.width, image.height) < _smallest) return null;
    final scale = min(
      1,
      min(
        maxLinkPictureWidth / image.width,
        maxLinkPictureHeight / image.height,
      ),
    );
    final width = max(1, (image.width * scale).round());
    final height = max(1, (image.height * scale).round());
    // Pages are white, so what is see-through was drawn for that.
    final pixels = await drawPixels(
      image,
      width,
      height,
      behind: const ui.Color(0xFFFFFFFF),
    );
    return await _pack(pixels, width, height);
  } finally {
    image.dispose();
  }
}

/// Apart from the rest, so that the other thread gets only this.
Future<Uint8List?> _pack(Uint8List pixels, int width, int height) =>
    Isolate.run(() {
      final png = writeBackdrop(pixels, width, height, bits: 2);
      return png.length > maxLinkPictureBytes ? null : png;
    });

/// The picture of a preview, from the server. The app unpacks it by itself, so nothing from
/// a stranger reaches a decoder that is not written in Dart.
@immutable
class LinkPicture extends ImageProvider<LinkPicture> {
  const LinkPicture(this.api, this.previewId);

  final Null9Api api;
  final String previewId;

  @override
  Future<LinkPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    LinkPicture key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    try {
      final read = await _unpack(await api.readLinkPicture(previewId));
      if (read == null ||
          read.width > maxLinkPictureWidth ||
          read.height > maxLinkPictureHeight) {
        throw const NotAPicture();
      }
      return ImageInfo(image: await imageOfPixels(read));
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  static Future<({int width, int height, Uint8List pixels})?> _unpack(
    Uint8List png,
  ) => Isolate.run(() => readBackdrop(png));

  @override
  bool operator ==(Object other) =>
      other is LinkPicture &&
      identical(other.api, api) &&
      other.previewId == previewId;

  @override
  int get hashCode => Object.hash(identityHashCode(api), previewId);
}
