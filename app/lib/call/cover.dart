import 'package:flutter/foundation.dart';

/// What viewers see instead of a shared screen while its person has the pause card up. In the
/// code it is called a cover, because a card is a graphics card here.
@immutable
class Cover {
  const Cover({required this.color, this.picture, this.keepsSound = false});

  /// Fills what [picture] leaves free.
  final CoverColor color;
  final CoverPicture? picture;

  /// Whether the sound of the computer still goes along.
  final bool keepsSound;
}

@immutable
class CoverColor {
  const CoverColor(this.red, this.green, this.blue);

  /// Each from 0 to 255.
  final int red;
  final int green;
  final int blue;
}

class CoverPicture {
  CoverPicture(this.width, this.height, this.pixels)
    : assert(width > 0 && width <= mostWidth),
      assert(height > 0 && height <= mostHeight),
      assert(pixels.length == width * height * 4);

  /// The most that the share part takes.
  static const mostWidth = 1920;
  static const mostHeight = 1080;

  final int width;
  final int height;

  /// Red, green, blue and alpha, a byte each.
  final Uint8List pixels;
}

/// How far the cover is.
enum Covering {
  /// Viewers see the screen.
  off,

  /// Asked for. New pictures of the screen don't go out any more, but viewers can still see
  /// one from before.
  coming,

  /// Viewers see the cover.
  shown,

  /// This share can't carry a cover, so its picture stopped instead.
  stopped;

  bool get isOn => this != off;

  /// Whether viewers see nothing of the screen for sure.
  bool get isDone => this == shown || this == stopped;
}
