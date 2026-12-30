import 'dart:math';

import 'package:flutter/widgets.dart';

import '../drawing.dart';
import '../scene_people.dart';
import 'dive_look.dart';

Color _darker(Color colour) =>
    Color.lerp(colour, const Color(0xFF000000), 0.32)!;

/// The fish that someone is, always the same one.
class Fish extends StatelessWidget {
  const Fish({super.key, required this.userId, required this.scale});

  final String userId;
  final double scale;

  static const size = Size(150, 96);

  static final _made = <int, List<Shape>>{};

  @override
  Widget build(BuildContext context) {
    final number = steadyNumber(userId);
    final kind = number % 3;
    final colour = (number ~/ 3) % DiveLook.fish.length;
    return Drawing(
      _made[colour * 3 + kind] ??= _shapes(kind, DiveLook.fish[colour]),
      size: size,
      scale: scale,
    );
  }

  static List<Shape> _eye(double x, double y, double size) => [
    Shape.circle(x, y, size, DiveLook.ink),
    Shape.circle(x - 2, y, size / 2, DiveLook.night),
  ];

  static List<Shape> _shapes(int kind, Color light) {
    final dark = _darker(light);
    return switch (kind) {
      0 => [
        Shape.fill('M104 48L142 18C136 40 136 56 142 80Z', dark),
        Shape.fill('M60 14C74 0 92 2 98 8L92 26Z', dark),
        Shape.fill('M8 50C24 16 84 8 118 48C84 90 24 84 8 50Z', light),
        Shape.fill(
          'M8 50C40 62 86 62 118 48C84 90 24 84 8 50Z',
          dark,
          opacity: 0.6,
        ),
        Shape.fill('M62 42C78 40 84 50 80 62C70 62 62 54 62 42Z', dark),
        ..._eye(34, 42, 9),
      ],
      1 => [
        Shape.fill('M96 48L130 26V70Z', dark),
        Shape.fill(
          'M20 50C40 40 60 20 96 0C84 26 98 40 104 48C98 58 84 72 96 96'
          'C60 78 40 60 20 50Z',
          light,
        ),
        Shape.fill('M66 20C58 40 58 60 66 78L78 86C68 62 68 36 78 12Z', dark),
        ..._eye(46, 45, 8),
      ],
      _ => [
        for (final arm in const [
          'M44 56C30 70 40 82 28 88',
          'M60 60C54 74 62 82 54 90',
          'M78 60C84 74 74 82 82 90',
          'M94 56C108 68 96 82 112 86',
        ])
          Shape.line(arm, light, 11),
        Shape.fill('M34 42C34 -8 104 -8 104 42C104 72 34 72 34 42Z', light),
        Shape.fill(
          'M84 6C112 20 110 66 74 64C92 52 98 26 84 6Z',
          dark,
          opacity: 0.6,
        ),
        ..._eye(54, 36, 9),
        ..._eye(78, 36, 9),
      ],
    };
  }
}

/// This person's own boat.
class Submarine extends StatelessWidget {
  const Submarine({super.key, required this.scale});

  final double scale;

  static const size = Size(180, 104);

  static final _shapes = [
    Shape.fill('M70 0H104V8H80V30H70Z', DiveLook.brass),
    Shape.fill('M150 40L178 22V86L150 68Z', DiveLook.brass),
    Shape.fill(
      'M45 26H125A35 35 0 0 1 125 96H45A35 35 0 0 1 45 26Z',
      DiveLook.yellow,
    ),
    Shape.fill(
      'M12 68C20 86 32 96 46 96H124C142 96 154 84 158 68Z',
      DiveLook.brass,
    ),
    Shape.circle(52, 58, 21, DiveLook.night),
    Shape.circle(52, 58, 16, const Color(0xFF86E0D2)),
    Shape.circle(100, 58, 9, DiveLook.night),
    Shape.circle(128, 58, 9, DiveLook.night),
  ];

  @override
  Widget build(BuildContext context) =>
      Drawing(_shapes, size: size, scale: scale);
}

/// A bottle with a letter in it. The glass shines while there is something to read.
class Bottle extends StatelessWidget {
  const Bottle({super.key, required this.isFresh});

  final bool isFresh;

  static List<Shape> _shapes(Color glass) => [
    Shape.fill(
      'M14 26H62C68 26 70 31 78 31H92V43H78C70 43 68 48 62 48H14'
      'C8 48 6 44 6 37C6 30 8 26 14 26Z',
      glass,
    ),
    Shape.fill('M90 30H99V44H90Z', const Color(0xFFA86A3E)),
    Shape.fill('M20 31H52V43H20Z', const Color(0xFFFFF6DC)),
    Shape.line('M13 30H56', DiveLook.ink, 3, opacity: 0.7),
  ];
  static final _fresh = _shapes(DiveLook.freshGlass);
  static final _old = _shapes(DiveLook.oldGlass);

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: -0.28,
    child: Drawing(isFresh ? _fresh : _old, size: const Size(100, 74)),
  );
}

/// The sky and the sea with a band for each room, darker the deeper it is.
class SeaPainter extends CustomPainter {
  const SeaPainter({required this.bands, required this.bandHeight});

  final int bands;
  final double bandHeight;

  /// The water of a band. Names stand on it, so the lightest one is dark enough for them.
  static Color waterAt(int band, int bands) {
    if (bands < 2) return DiveLook.water.first;
    final at = band / (bands - 1) * (DiveLook.water.length - 1);
    final low = min(at.floor(), DiveLook.water.length - 2);
    final water = Color.lerp(
      DiveLook.water[low],
      DiveLook.water[low + 1],
      at - low,
    )!;
    // Among many, each still has an edge to the next.
    return band.isOdd && bands > 5
        ? Color.lerp(water, DiveLook.night, 0.22)!
        : water;
  }

  static final _reef = [
    Shape.fill(
      'M230 180C226 140 250 130 246 96C262 120 256 150 262 180ZM262 180'
      'C270 130 296 120 290 70C312 112 292 150 296 180Z',
      DiveLook.coral,
    ),
    Shape.fill(
      'M296 180C300 155 330 155 334 130C346 156 330 170 332 180Z',
      DiveLook.sponge,
    ),
    Shape.fill(
      'M880 180C850 180 850 144 880 144C884 120 920 120 924 144'
      'C956 144 956 180 924 180Z',
      DiveLook.sponge,
    ),
    Shape.fill(
      'M960 180C964 130 944 120 950 86C974 112 966 130 978 144'
      'C986 120 1002 116 1000 90C1016 130 994 150 996 180Z',
      DiveLook.coral,
    ),
  ];
  static final _wreck = [
    Shape.fill(
      'M330 182C300 160 296 130 300 110L560 138C552 160 540 176 520 186Z',
      DiveLook.wood,
    ),
    Shape.fill('M300 110L560 138L556 150L298 122Z', DiveLook.plank),
    Shape.fill(
      'M392 122L410 30L418 31L404 124ZM478 132L486 76L494 77L488 133Z',
      DiveLook.plank,
    ),
    Shape.circle(360, 142, 9, DiveLook.night),
    Shape.circle(410, 148, 9, DiveLook.night),
    Shape.circle(460, 154, 9, DiveLook.night),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    for (var band = 0; band < bands; band++) {
      final top = band * bandHeight;
      final colour = waterAt(band, bands);
      canvas.drawRect(
        Rect.fromLTRB(0, top, size.width, size.height),
        fill..color = colour,
      );
      if (band == 0) continue;
      // The edge to the band above rolls a little.
      final edge = Path()..moveTo(0, top);
      for (var x = 0.0; x < size.width; x += 360) {
        edge.relativeQuadraticBezierTo(90, -14, 180, 0);
        edge.relativeQuadraticBezierTo(90, 14, 180, 0);
      }
      edge
        ..lineTo(size.width + 360, top + 16)
        ..lineTo(0, top + 16)
        ..close();
      canvas.drawPath(edge, fill);
    }
    void put(List<Shape> shapes, int band, double x, double strength) {
      canvas
        ..save()
        ..translate(x, (band + 1) * bandHeight - 182)
        ..saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, strength));
      for (final shape in shapes) {
        shape.paint(canvas);
      }
      canvas
        ..restore()
        ..restore();
    }

    // Dim, because people and their names swim in front.
    if (bands > 1) put(_reef, 1, size.width * 0.05, 0.34);
    if (bands > 2) put(_wreck, 2, size.width * 0.16, 0.5);
    final floor = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(0, floor)
        ..lineTo(0, floor - 20)
        ..cubicTo(
          size.width * 0.3,
          floor - 46,
          size.width * 0.6,
          floor - 4,
          size.width,
          floor - 30,
        )
        ..lineTo(size.width, floor)
        ..close(),
      fill..color = DiveLook.rock,
    );
    final random = Random(9);
    fill.color = DiveLook.glow.withValues(alpha: 0.7);
    for (var n = 0; n < size.width ~/ 110; n++) {
      canvas.drawCircle(
        Offset(
          random.nextDouble() * size.width,
          floor - 24 - random.nextDouble() * bandHeight * 0.6,
        ),
        1.5 + random.nextDouble() * 1.5,
        fill,
      );
    }
  }

  @override
  bool shouldRepaint(SeaPainter old) =>
      old.bands != bands || old.bandHeight != bandHeight;
}

/// The evening sky with the first waves.
class DuskPainter extends CustomPainter {
  const DuskPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sky = Offset.zero & size;
    canvas.drawRect(
      sky,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [DiveLook.duskTop, DiveLook.duskLow],
        ).createShader(sky),
    );
    final top = size.height - 10;
    final waves = Path()..moveTo(0, top);
    for (var x = 0.0; x < size.width; x += 240) {
      waves
        ..relativeQuadraticBezierTo(60, -14, 120, 0)
        ..relativeQuadraticBezierTo(60, 14, 120, 0);
    }
    waves
      ..lineTo(size.width + 240, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(waves, Paint()..color = DiveLook.water.first);
  }

  @override
  bool shouldRepaint(DuskPainter old) => false;
}
