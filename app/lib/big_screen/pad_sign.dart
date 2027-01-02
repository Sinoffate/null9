import 'package:material_ui/material_ui.dart';

import 'big_screen.dart';
import 'pads.dart';

/// Which of the four buttons does something, as it is printed on the gamepad that was used
/// last. Nothing for a keyboard or remote that has no such button.
class PadSign extends StatelessWidget {
  const PadSign({
    super.key,
    required this.button,
    required this.screen,
    required this.colour,
    this.size = 34,
  });

  final PadButton button;
  final BigScreen screen;
  final Color colour;
  final double size;

  static bool isThere(BigScreen screen, PadButton button) =>
      screen.device == BigDevice.pad ||
      button == PadButton.select ||
      button == PadButton.back;

  static const _printed = {
    PadSigns.letters: {
      PadButton.select: 'A',
      PadButton.back: 'B',
      PadButton.mute: 'X',
      PadButton.deafen: 'Y',
    },
    PadSigns.nintendo: {
      PadButton.select: 'B',
      PadButton.back: 'A',
      PadButton.mute: 'Y',
      PadButton.deafen: 'X',
    },
  };

  static const _shapes = {
    PadButton.select: Icons.close,
    PadButton.back: Icons.circle_outlined,
    PadButton.mute: Icons.crop_square,
    PadButton.deafen: Icons.change_history,
  };

  @override
  Widget build(BuildContext context) {
    if (!isThere(screen, button)) return const SizedBox.shrink();
    if (screen.hasRemote) {
      return _frame(
        child: Icon(
          button == PadButton.select ? Icons.circle : Icons.undo,
          size: size * (button == PadButton.select ? 0.35 : 0.6),
          color: colour,
        ),
      );
    }
    if (screen.device != BigDevice.pad) {
      return _frame(
        width: null,
        child: _text(button == PadButton.select ? 'Enter' : 'Esc', 0.5),
      );
    }
    return switch (screen.signs) {
      PadSigns.places => CustomPaint(
        size: Size.square(size),
        painter: _Places(button, colour),
      ),
      PadSigns.shapes => _frame(
        child: Icon(_shapes[button], size: size * 0.55, color: colour),
      ),
      final signs => _frame(child: _text(_printed[signs]![button]!, 0.58)),
    };
  }

  Widget _text(String text, double part) => Text(
    text,
    textScaler: TextScaler.noScaling,
    style: TextStyle(
      fontSize: size * part,
      height: 1,
      fontWeight: FontWeight.bold,
      color: colour,
    ),
  );

  Widget _frame({required Widget child, double? width = 0}) => Container(
    width: width == null ? null : size,
    height: size,
    padding: width == null ? const EdgeInsets.symmetric(horizontal: 10) : null,
    alignment: width == null ? null : Alignment.center,
    decoration: BoxDecoration(
      border: Border.all(color: colour, width: 2),
      borderRadius: BorderRadius.circular(width == null ? 8 : size / 2),
    ),
    child: width == null ? Center(widthFactor: 1, child: child) : child,
  );
}

/// The four buttons, with one filled.
class _Places extends CustomPainter {
  const _Places(this.button, this.colour);

  final PadButton button;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final far = size.width * 0.32, radius = size.width * 0.15;
    for (final (one, way) in [
      (PadButton.select, const Offset(0, 1)),
      (PadButton.back, const Offset(1, 0)),
      (PadButton.mute, const Offset(-1, 0)),
      (PadButton.deafen, const Offset(0, -1)),
    ]) {
      canvas.drawCircle(
        middle + way * far,
        one == button ? radius * 1.25 : radius,
        Paint()
          ..color = colour
          ..strokeWidth = 1.6
          ..style = one == button ? PaintingStyle.fill : PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_Places old) =>
      old.button != button || old.colour != colour;
}
