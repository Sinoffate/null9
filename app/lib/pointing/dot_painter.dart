import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Where the picture lies inside [within], without the black beside it. Null while there is
/// none. The picture itself knows its shape, whoever sends it and however it is shown.
Rect? pictureIn(RenderObject? picture, RenderBox within) {
  if (picture == null || !picture.attached) return null;
  Rect? found;
  void look(RenderObject one) {
    if (found != null) return;
    final shown = switch (one) {
      TextureBox(:final size) => Offset.zero & size,
      RenderImage(:final image?, :final size) => Alignment.center.inscribe(
        applyBoxFit(
          BoxFit.contain,
          Size(image.width.toDouble(), image.height.toDouble()),
          size,
        ).destination,
        Offset.zero & size,
      ),
      _ => null,
    };
    if (shown == null) return one.visitChildren(look);
    found = MatrixUtils.transformRect(one.getTransformTo(within), shown);
  }

  look(picture);
  return (found?.isEmpty ?? true) ? null : found;
}

/// The dot of someone who points, with their name. The same look is in
/// `screen_dot_window.cpp`, for the real screen.
class DotPainter extends CustomPainter {
  DotPainter({
    required this.place,
    required this.name,
    required this.isPressed,
    required this.fade,
    required this.textScaler,
    required super.repaint,
  });

  /// The middle of the dot, and the picture that the name stays in.
  final (Offset, Rect)? Function() place;
  final String name;
  final bool Function() isPressed;

  /// How much of it is gone.
  final Animation<double> fade;
  final TextScaler textScaler;

  static const _dark = Color(0xFF0A1A1E);
  static const _blue = Color(0xFF2F6BFF);

  /// From the middle of the dot to the nearest corner of the name.
  static const nameOffset = Offset(14, 18);

  /// Where the name of this [size] goes. It is below and to the right of [dot] unless
  /// [picture] ends there.
  static Rect nameAt(Offset dot, Size size, Rect picture) {
    final x = dot.dx + nameOffset.dx, y = dot.dy + nameOffset.dy;
    return Offset(
          x + size.width <= picture.right
              ? x
              : dot.dx - nameOffset.dx - size.width,
          y + size.height <= picture.bottom
              ? y
              : dot.dy - nameOffset.dy - size.height,
        ) &
        size;
  }

  void _ring(Canvas canvas, Offset at, double radius, double width) {
    final ring = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawCircle(
        at,
        radius,
        ring
          ..color = _dark
          ..strokeWidth = width + 3,
      )
      ..drawCircle(
        at,
        radius,
        ring
          ..color = const Color(0xFFFFFFFF)
          ..strokeWidth = width,
      );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final where = place();
    if (where == null || fade.value >= 1) return;
    final (at, picture) = where;
    if (fade.value > 0) {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Color.fromRGBO(0, 0, 0, 1 - fade.value),
      );
    }
    _ring(canvas, at, isPressed() ? 28 : 17, 3);
    _ring(canvas, at, 7, 2.5);
    canvas.drawCircle(at, 6, Paint()..color = _blue);
    final words = TextPainter(
      text: TextSpan(
        text: name,
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 14,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: min(200, max(40, picture.width / 2)));
    final box = nameAt(at, Size(words.width + 16, words.height + 6), picture);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(5)),
      Paint()..color = _dark,
    );
    words
      ..paint(canvas, box.topLeft + const Offset(8, 3))
      ..dispose();
    if (fade.value > 0) canvas.restore();
  }

  @override
  bool shouldRepaint(DotPainter old) =>
      old.name != name || old.textScaler != textScaler;
}
