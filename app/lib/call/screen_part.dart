import 'dart:math';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'share_preview.dart';
import 'share_support.dart';

/// The part of a screen that viewers see, in dots of the screen. All its numbers are even,
/// because two dots next to each other share one color in what goes out.
@immutable
class ScreenPart {
  const ScreenPart._(this.left, this.top, this.width, this.height, this.of);

  /// The nearest to these edges that [of] has room for.
  factory ScreenPart.between(
    double left,
    double top,
    double right,
    double bottom, {
    required PictureSize of,
  }) {
    final (x, width) = _span(left, right, of.width, leastOf(of).width);
    final (y, height) = _span(top, bottom, of.height, leastOf(of).height);
    return ScreenPart._(x, y, width, height, of);
  }

  /// In the middle, with the shape of an ordinary screen and half the dots of one.
  factory ScreenPart.middle(PictureSize of) {
    final scale = min(of.width / 16, of.height / 9) * sqrt1_2;
    return ScreenPart.between(
      of.width / 2 - 8 * scale,
      of.height / 2 - 4.5 * scale,
      of.width / 2 + 8 * scale,
      of.height / 2 + 4.5 * scale,
      of: of,
    );
  }

  factory ScreenPart.leftHalf(PictureSize of) =>
      ScreenPart.between(0, 0, of.width / 2, of.height.toDouble(), of: of);

  factory ScreenPart.rightHalf(PictureSize of) => ScreenPart.between(
    of.width / 2,
    0,
    of.width.toDouble(),
    of.height.toDouble(),
    of: of,
  );

  final int left;
  final int top;
  final int width;
  final int height;

  /// The size of the screen that it was chosen on. On another one it counts for nothing.
  final PictureSize of;

  /// Where it is on the screen, whose width and height count as 1.
  Rect get area => Rect.fromLTRB(
    left / of.width,
    top / of.height,
    right / of.width,
    bottom / of.height,
  );

  int get right => left + width;
  int get bottom => top + height;
  PictureSize get size => (width: width, height: height);

  /// The smallest part of [of]. Graphics cards can't encode much smaller pictures.
  static PictureSize leastOf(PictureSize of) => (
    width: min(256, _even(of.width.toDouble())),
    height: min(144, _even(of.height.toDouble())),
  );

  /// As large as before, but elsewhere.
  ScreenPart moved(double right, double down) {
    final x = (left + right).clamp(0, of.width - width).toDouble();
    final y = (top + down).clamp(0, of.height - height).toDouble();
    return ScreenPart._(_even(x), _even(y), width, height, of);
  }

  /// With each edge pulled this far, as far as the screen and the smallest size allow. The
  /// other edges stay where they are.
  ScreenPart stretched({
    double left = 0,
    double top = 0,
    double right = 0,
    double bottom = 0,
  }) {
    final least = leastOf(of);
    final (x, width) = _pulled(
      this.left,
      this.right,
      left,
      right,
      of.width,
      least.width,
    );
    final (y, height) = _pulled(
      this.top,
      this.bottom,
      top,
      bottom,
      of.height,
      least.height,
    );
    return ScreenPart._(x, y, width, height, of);
  }

  static (int, int) _pulled(
    int low,
    int high,
    double lowBy,
    double highBy,
    int whole,
    int least,
  ) {
    final from = _even((low + lowBy).clamp(0, high - least).toDouble());
    final to = _even(
      (high + highBy).clamp(from + least, _even(whole.toDouble())).toDouble(),
    );
    return (from, to - from);
  }

  static (int, int) _span(double a, double b, int whole, int least) {
    final end = _even(whole.toDouble());
    final low = _even(min(a, b).clamp(0, end).toDouble());
    final high = _even(max(a, b).clamp(0, end).toDouble());
    final length = max(high - low, least);
    return (min(low, end - length), length);
  }

  static int _even(double number) => number ~/ 2 * 2;

  Map<String, Object> toJson() => {
    'left': left,
    'top': top,
    'width': width,
    'height': height,
    'of': [of.width, of.height],
  };

  @override
  bool operator ==(Object other) =>
      other is ScreenPart &&
      other.left == left &&
      other.top == top &&
      other.size == size &&
      other.of == of;

  @override
  int get hashCode => Object.hash(left, top, size, of);

  @override
  String toString() => '$width × $height at $left, $top of $of';
}

/// How much of the screen viewers see of what this person shares.
enum Framing {
  /// All of it.
  whole,

  /// Only a [ScreenPart].
  part,

  /// Nothing, because the screen is not the one that the part was chosen on any more.
  lost;

  bool get isInPart => this != whole;
}

/// The whole screen, for the person who chooses a part of it. Nothing of this leaves the
/// device.
class ScreenLook {
  const ScreenLook({
    required this.size,
    required this.pictures,
    required this.onSize,
    required this.over,
  });

  /// It can change meanwhile.
  final ValueListenable<PictureSize> size;

  /// A new one each second while someone listens.
  final Stream<PreviewPicture> pictures;

  /// Told how large the pictures should be.
  final void Function(int width, int height) onSize;

  /// Completes when nothing captures the screen any more.
  final Future<void> over;
}

/// Asks the person which part of a screen viewers may see. Null if they may see nothing.
typedef PickPart = Future<ScreenPart?> Function(ScreenLook look);

/// What this person shares, as long as it is only a part of a screen.
abstract interface class SharedPart {
  ScreenLook get look;

  /// The newest part that was chosen.
  ScreenPart get part;

  /// Shows viewers [part] from now on. While they see another one, the share has to be
  /// covered, or this does nothing.
  void place(ScreenPart part);
}
