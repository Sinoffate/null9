import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

const aiIcon = Icons.smart_toy_outlined;

/// The dashed line around everything that the AI wrote or is about to write. Nothing that a
/// person wrote has one.
class AiFrame extends StatelessWidget {
  const AiFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CustomPaint(
      // Over the bar, which reaches the edge.
      foregroundPainter: _Dashes(palette.muted, palette.corners),
      child: ClipRRect(borderRadius: palette.corners, child: child),
    );
  }
}

class _Dashes extends CustomPainter {
  const _Dashes(this.colour, this.corners);

  final Color colour;
  final BorderRadius corners;

  static const _dash = 4.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = Path()
      ..addRRect(corners.toRRect(Offset.zero & size).deflate(0.5));
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final part in edge.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += _dash + _gap) {
        canvas.drawPath(part.extractPath(at, at + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) =>
      old.colour != colour || old.corners != corners;
}
