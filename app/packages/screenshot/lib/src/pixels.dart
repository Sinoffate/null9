import 'dart:math';
import 'dart:typed_data';

/// A picture as plain pixels: red, green, blue and alpha, a byte each, row by row.
class Pixels {
  Pixels(this.width, this.height, this.bytes) {
    if (width <= 0 || height <= 0 || bytes.length != width * height * 4) {
      throw ArgumentError('These are not $width x $height pixels');
    }
  }

  /// A black one.
  factory Pixels.black(int width, int height) {
    final bytes = Uint8List(width * height * 4);
    _words(bytes).fillRange(0, width * height, _word(0, 0, 0));
    return Pixels(width, height, bytes);
  }

  final int width;
  final int height;
  final Uint8List bytes;

  Rectangle<int> get area => Rectangle(0, 0, width, height);

  /// The part inside [part], which is cut off at the edges. Null if nothing is left.
  Pixels? cutOut(Rectangle<int> part) {
    final inside = area.intersection(part);
    if (inside == null || inside.width == 0 || inside.height == 0) return null;
    final cut = Pixels(
      inside.width,
      inside.height,
      Uint8List(inside.width * inside.height * 4),
    );
    cut._take(this, from: inside, x: 0, y: 0);
    return cut;
  }

  /// A copy in which everything inside [parts] is gone. Each part becomes one color, which
  /// says nothing about what was there. A blur or a mosaic would: both are made from it.
  Pixels covered(Iterable<Cover> parts) {
    final copy = Uint8List.fromList(bytes);
    final words = _words(copy);
    for (final Cover(:part, :red, :green, :blue) in parts) {
      final inside = area.intersection(part);
      if (inside == null) continue;
      final color = _word(red, green, blue);
      for (var y = inside.top; y < inside.bottom; y++) {
        words.fillRange(
          y * width + inside.left,
          y * width + inside.right,
          color,
        );
      }
    }
    return Pixels(width, height, copy);
  }

  /// Whether there is nothing but black. Some games in exclusive full screen give that.
  bool get isBlack {
    final colors = _word(255, 255, 255) & ~_word(0, 0, 0);
    return _words(bytes).every((word) => word & colors == 0);
  }

  /// Copies [from] of [other] to [x] and [y]. Both have to be inside.
  void _take(
    Pixels other, {
    required Rectangle<int> from,
    required int x,
    required int y,
  }) {
    for (var row = 0; row < from.height; row++) {
      final start = ((from.top + row) * other.width + from.left) * 4;
      final to = ((y + row) * width + x) * 4;
      bytes.setRange(to, to + from.width * 4, other.bytes, start);
    }
  }

  /// The same memory, a pixel at a time.
  static Uint32List _words(Uint8List bytes) =>
      Uint32List.sublistView(bytes, 0, bytes.length);

  /// A pixel that nothing shines through.
  static int _word(int red, int green, int blue) =>
      ByteData.sublistView(Uint8List.fromList([red, green, blue, 255]))
          .getUint32(0, Endian.host);
}

/// A part of a picture that nobody should see.
class Cover {
  const Cover(this.part, {this.red = 0, this.green = 0, this.blue = 0});

  final Rectangle<int> part;
  final int red;
  final int green;
  final int blue;
}

/// What one screen showed.
class ScreenPicture {
  const ScreenPicture({
    required this.left,
    required this.top,
    required this.scale,
    required this.pixels,
  });

  /// Where it stands among the other screens, in pixels. Can be below zero.
  final int left;
  final int top;

  /// How much larger than usual this screen shows text.
  final double scale;
  final Pixels pixels;

  Rectangle<int> get area => Rectangle(left, top, pixels.width, pixels.height);
}

/// The space that all [screens] take up together.
Rectangle<int> areaOf(Iterable<ScreenPicture> screens) =>
    screens.map((screen) => screen.area).reduce((a, b) => a.boundingBox(b));

/// What was inside [part] of the space that [areaOf] measures, which can go over several
/// screens. Where there is no screen, it is black. Null if it is on none.
Pixels? cutOutOf(Iterable<ScreenPicture> screens, Rectangle<int> part) {
  final all = areaOf(screens).intersection(part);
  if (all == null || all.width == 0 || all.height == 0) return null;
  Pixels? picture;
  for (final screen in screens) {
    final shared = screen.area.intersection(all);
    if (shared == null || shared.width == 0 || shared.height == 0) continue;
    picture ??= Pixels.black(all.width, all.height);
    picture._take(
      screen.pixels,
      from: Rectangle(
        shared.left - screen.left,
        shared.top - screen.top,
        shared.width,
        shared.height,
      ),
      x: shared.left - all.left,
      y: shared.top - all.top,
    );
  }
  return picture;
}
