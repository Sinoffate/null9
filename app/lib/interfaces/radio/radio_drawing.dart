import 'dart:math';

import 'package:flutter/widgets.dart';

import '../drawing.dart';
import 'radio_look.dart';

/// The wall, the shelf and the empty radio, which stand still.
class RadioCase extends CustomPainter {
  const RadioCase(this.around, {this.corner = 56});

  /// What is left free around the front of the radio. The wood below it stands in there.
  final EdgeInsets around;

  /// How round the upper corners are.
  final double corner;

  /// The wood below the front, down to the shelf.
  static const foot = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final front = around.deflateRect(Offset.zero & size);
    final fill = Paint();
    canvas.drawRect(Offset.zero & size, fill..color = RadioLook.wall);
    fill.color = RadioLook.stripe;
    for (var x = 37.0; x < width; x += 120) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 46, height), fill);
    }
    canvas.drawRect(
      Rect.fromLTRB(0, front.bottom - 6, width, height),
      fill..color = RadioLook.shelf,
    );
    RRect shape(double from, double to) => RRect.fromLTRBAndCorners(
      front.left,
      from,
      front.right,
      to,
      topLeft: Radius.circular(corner),
      topRight: Radius.circular(corner),
      bottomLeft: const Radius.circular(36),
      bottomRight: const Radius.circular(36),
    );
    final Rect(:top, :bottom) = front;
    canvas
      ..drawRRect(shape(top + 10, bottom + foot), fill..color = RadioLook.side)
      // Light on the upper edge.
      ..drawRRect(shape(top, bottom), fill..color = RadioLook.shine)
      ..drawRRect(shape(top + 9, bottom), fill..color = RadioLook.body);
  }

  @override
  bool shouldRepaint(RadioCase old) =>
      old.around != around || old.corner != corner;
}

/// The loudspeaker behind its slats.
class RadioSpeaker extends CustomPainter {
  const RadioSpeaker();

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(min(size.width / 2, 120)),
    );
    final cloth = frame.deflate(10);
    canvas
      ..drawRRect(frame, Paint()..color = RadioLook.hollow)
      ..drawRRect(cloth, Paint()..color = RadioLook.cloth)
      ..save()
      ..clipRRect(cloth);
    final slat = Paint()..color = RadioLook.slat;
    for (var y = 30.0; y < size.height; y += 40) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 16), slat);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(RadioSpeaker old) => false;
}

/// Two green fans that meet when the needle stands on a room.
class TuningEye extends StatelessWidget {
  const TuningEye({super.key, required this.gap, required this.size});

  /// What stays dark between them, from 0 to 1.
  final double gap;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _EyePainter(gap));
}

class _EyePainter extends CustomPainter {
  const _EyePainter(this.gap);

  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width / 2;
    final dark = 0.12 + gap * 2.2;
    final fill = Paint();
    canvas
      ..drawCircle(centre, radius, fill..color = RadioLook.socket)
      ..drawCircle(centre, radius * 0.81, fill..color = RadioLook.eyeBack)
      ..drawArc(
        Rect.fromCircle(center: centre, radius: radius * 0.81),
        pi / 2 + dark / 2,
        2 * pi - dark,
        true,
        fill..color = RadioLook.eye,
      )
      ..drawCircle(centre, radius * 0.25, fill..color = RadioLook.socket);
  }

  @override
  bool shouldRepaint(_EyePainter old) => old.gap != gap;
}

/// How brightly the wire in a tube glows.
enum Glow { cold, low, warm, bright }

/// Someone's tube, without their name.
class Tube extends StatelessWidget {
  const Tube({super.key, required this.glow, required this.height});

  final Glow glow;
  final double height;

  static const _size = Size(130, 206);
  static double widthFor(double height) => height * _size.width / _size.height;

  static final _glass = [
    Shape.fill(
      'M27 176V62C27 30 46 22 56 18V8H74V18C84 22 103 30 103 62V176Z',
      const Color(0xFF5F7D80),
      opacity: 0.75,
    ),
    Shape.line(
      'M36 170V66C36 44 46 36 54 32',
      const Color(0xFFDFF3F0),
      5,
      opacity: 0.7,
    ),
    Shape.fill('M48 66H82V140H48Z', const Color(0xFF26383A)),
  ];
  static final _base = Shape.fill('M22 172H108V206H22Z', RadioLook.socket);

  static List<Shape> _lit(Color wire, double halo) => [
    Shape.circle(65, 86, 64, const Color(0xFFFF9A3D), opacity: halo),
    ..._glass,
    Shape.line('M56 140V78L65 100L74 78V140', wire, 6),
    _base,
  ];

  static final _drawings = {
    Glow.cold: _lit(const Color(0xFF8A5A3A), 0.03),
    Glow.low: _lit(const Color(0xFF8A5A3A), 0.06),
    Glow.warm: _lit(const Color(0xFFFF9A3D), 0.16),
    Glow.bright: _lit(const Color(0xFFFFF0B8), 0.6),
  };

  @override
  Widget build(BuildContext context) =>
      Drawing(_drawings[glow]!, size: _size, scale: height / _size.height);
}

/// The radio in small, for the settings.
class RadioPicture extends StatelessWidget {
  const RadioPicture({super.key});

  static final _shapes = [
    Shape.fill('M0 0H200V110H0Z', RadioLook.wall),
    Shape.fill('M0 98H200V110H0Z', RadioLook.shelf),
    for (final (x, wire) in const [
      (92.0, Color(0xFFFF9A3D)),
      (116.0, Color(0xFFFFF0B8)),
      (140.0, Color(0xFFFF9A3D)),
    ]) ...[
      Shape.circle(x, 24, 11, const Color(0xFFFF9A3D), opacity: 0.35),
      Shape.line('M$x 40V20', const Color(0xFF5F7D80), 13),
      Shape.line('M$x 34V20', wire, 3),
    ],
    Shape.fill(
      'M14 54Q14 36 32 36H168Q186 36 186 54V92Q186 100 178 100H22Q14 100 14 92Z',
      RadioLook.body,
    ),
    Shape.fill(
      'M24 68Q24 46 43 46Q62 46 62 68Q62 90 43 90Q24 90 24 68Z',
      RadioLook.cloth,
    ),
    Shape.line('M32 58H54M30 68H56M32 78H54', RadioLook.slat, 4),
    Shape.fill('M72 46H132V70H72Z', RadioLook.glassOn),
    Shape.line('M96 46V70', RadioLook.needle, 3),
    for (var n = 0; n < 4; n++)
      Shape.fill(
        'M${72 + n * 16} 80H${84 + n * 16}V90H${72 + n * 16}Z',
        RadioLook.key,
      ),
    Shape.fill('M142 46H176V90H142Z', const Color(0xFFF4ECD6)),
  ];

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    child: Drawing(_shapes, size: const Size(200, 110)),
  );
}
