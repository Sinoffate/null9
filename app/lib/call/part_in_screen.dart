import 'package:flutter/widgets.dart';

import 'screen_part.dart';
import 'share_preview.dart';

/// The color of the frame, as on the screen itself under Windows. It has a dark line on both
/// sides, so it shows on every picture.
const frameColor = Color(0xffffd24d);
const frameEdge = Color(0xff10201f);

/// The whole screen with a frame around the part that viewers see, only for the person who
/// shares it.
class PartInScreen extends StatelessWidget {
  const PartInScreen({super.key, required this.look, required this.part});

  final ScreenLook look;
  final ScreenPart part;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: look.size,
    builder: (context, size, _) => Center(
      child: AspectRatio(
        aspectRatio: size.width / size.height,
        child: CustomPaint(
          foregroundPainter: part.of == size ? FramePainter(part) : null,
          child: PartPreview(pictures: look.pictures, onSize: look.onSize),
        ),
      ),
    ),
  );
}

/// Darkens what viewers don't see of a screen, and draws the frame.
class FramePainter extends CustomPainter {
  const FramePainter(this.part, {this.hasHandles = false, this.focus});

  final ScreenPart part;

  /// Whether the frame can be pulled.
  final bool hasHandles;

  /// The color of a second line, around a frame that the keyboard moves.
  final Color? focus;

  /// Where [part] is in a picture of its screen of this [size].
  static Rect placeOf(ScreenPart part, Size size) {
    final x = size.width / part.of.width, y = size.height / part.of.height;
    return Rect.fromLTRB(
      part.left * x,
      part.top * y,
      part.right * x,
      part.bottom * y,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = placeOf(part, size);
    final whole = Offset.zero & size;
    canvas
      ..clipRect(whole.inflate(8))
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(whole)
          ..addRect(frame),
        Paint()..color = const Color(0xa6000000),
      );
    Paint line(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas
      ..drawRect(frame, line(frameEdge, hasHandles ? 5 : 3))
      ..drawRect(frame, line(frameColor, hasHandles ? 3 : 1.5));
    if (focus case final color?) {
      canvas
        ..drawRect(frame.inflate(6), line(frameEdge, 5))
        ..drawRect(frame.inflate(6), line(color, 3));
    }
    if (!hasHandles) return;
    for (final x in [frame.left, frame.center.dx, frame.right]) {
      for (final y in [frame.top, frame.center.dy, frame.bottom]) {
        final at = Offset(x, y);
        if (at == frame.center) continue;
        final handle = RRect.fromRectAndRadius(
          Rect.fromCenter(center: at, width: 12, height: 12),
          const Radius.circular(3),
        );
        canvas
          ..drawRRect(handle, Paint()..color = frameColor)
          ..drawRRect(handle, line(frameEdge, 2));
      }
    }
  }

  @override
  bool shouldRepaint(FramePainter old) =>
      old.part != part || old.hasHandles != hasHandles || old.focus != focus;
}
