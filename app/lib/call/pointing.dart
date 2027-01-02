import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Where someone points at a shared picture. 0 is its left or top edge, and 1 the right or
/// the bottom one.
class PointedDot {
  const PointedDot(this.x, this.y, {this.isPressed = false});

  final double x;
  final double y;

  /// The ring is larger for a moment. It presses nothing.
  final bool isPressed;

  /// The same place in something larger, of which the picture is only this [area].
  PointedDot within(Rect area) => PointedDot(
    area.left + x * area.width,
    area.top + y * area.height,
    isPressed: isPressed,
  );

  /// All of something, for [within].
  static const everything = Rect.fromLTWH(0, 0, 1, 1);
}

/// The dot on one share, which goes away by itself. It tells its listeners about each place,
/// many times a second.
class DotOnShare extends ValueNotifier<PointedDot?> {
  DotOnShare() : super(null);

  /// How long it stays after it stopped moving.
  static const staysFor = Duration(seconds: 3);

  Timer? _going;

  void show(PointedDot dot) {
    _going?.cancel();
    _going = Timer(staysFor, clear);
    value = dot;
  }

  void clear() {
    _going?.cancel();
    value = null;
  }
}

/// What the person here can do with pointing on a share that they watch.
enum PointingTurn {
  none,

  /// The sharer lets them. Nothing is sent before they start.
  offered,

  /// What their mouse does on the picture goes to everyone who watches.
  on,

  /// The picture is covered. It goes on with the picture.
  resting,

  /// The sharer ended it a moment ago.
  ended,

  /// The sharer lets someone else, a moment ago.
  passedOn,
}
