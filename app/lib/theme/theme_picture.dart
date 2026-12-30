import 'dart:isolate';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../profiles/picture_format.dart';

/// The picture that a theme has behind the messages.
@immutable
class ThemePicture {
  ThemePicture._(this.png) : id = sha256.convert(png).toString();

  /// Null for anything that the app would not have written itself. Unpacks the whole
  /// picture, so keep it away from the thread that draws.
  static ThemePicture? check(Uint8List png) =>
      readBackdrop(png) == null ? null : ThemePicture._(png);

  /// A picture that [check] passed before it was kept under [id] on this device. Null if
  /// it has changed since.
  static ThemePicture? kept(String id, Uint8List png) {
    final picture = ThemePicture._(png);
    return picture.id == id ? picture : null;
  }

  final Uint8List png;

  /// Worked out from what is in it, so it is safe as the name of a file.
  final String id;

  @override
  bool operator ==(Object other) => other is ThemePicture && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Draws a [ThemePicture]. The app unpacks it by itself, and gives the system only pixels.
@immutable
class ThemePictureImage extends ImageProvider<ThemePictureImage> {
  const ThemePictureImage(this.picture, {this.isSmall = false});

  /// The most pixels on a side of a small one. At full size a picture takes 10 MB of
  /// memory, which is too much for each preview in a list.
  static const smallSide = 480;

  final ThemePicture picture;
  final bool isSmall;

  @override
  Future<ThemePictureImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ThemePictureImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    final read = await _unpack(picture.png);
    if (read == null) throw const FormatException('Not a picture of a theme');
    return ImageInfo(
      image: await drawPixels(read, maxSide: isSmall ? smallSide : null),
    );
  }

  /// Apart from [_load], so that the other thread gets nothing but the bytes.
  static Future<({int width, int height, Uint8List pixels})?> _unpack(
    Uint8List png,
  ) => Isolate.run(() => readBackdrop(png));

  @override
  bool operator ==(Object other) =>
      other is ThemePictureImage &&
      other.picture == picture &&
      other.isSmall == isSmall;

  @override
  int get hashCode => Object.hash(picture, isSmall);
}

/// What [readBackdrop] unpacked, as something to draw. No side is longer than [maxSide].
Future<ui.Image> drawPixels(
  ({int width, int height, Uint8List pixels}) read, {
  int? maxSide,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(read.pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: read.width,
    height: read.height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final longest = max(read.width, read.height);
  final scale = maxSide == null ? 1 : min(1, maxSide / longest);
  final codec = await descriptor.instantiateCodec(
    targetWidth: max(1, (read.width * scale).round()),
    targetHeight: max(1, (read.height * scale).round()),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}
