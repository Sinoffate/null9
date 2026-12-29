import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// Draws [text] as a QR code, on this device. Always black on white, whatever the theme,
/// because many scanners need that.
class QrPicture extends StatelessWidget {
  QrPicture(String text, {super.key, required this.label, this.size = 220})
    : _image = QrImage(
        QrCode(
          payload: QrPayload.fromString(text),
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        ),
      );

  /// For a screen reader.
  final String label;
  final double size;
  final QrImage _image;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    image: true,
    child: CustomPaint(size: Size.square(size), painter: _QrPainter(_image)),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.image);

  /// The empty edge that scanners look for, in squares.
  static const _edge = 4;

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final square = size.width / (image.moduleCount + 2 * _edge);
    final dark = Path();
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        dark.addRect(
          Rect.fromLTWH(
            (column + _edge) * square,
            (row + _edge) * square,
            square,
            square,
          ),
        );
      }
    }
    // Smoothed edges would leave thin lines between the squares.
    canvas.drawPath(
      dark,
      Paint()
        ..color = Colors.black
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
