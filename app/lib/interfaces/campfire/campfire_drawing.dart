import 'dart:math';

import 'package:flutter/widgets.dart';

import '../drawing.dart';
import 'campfire_look.dart';

/// The hills, the trees and the ground, which are never made again unless the window
/// changes.
class NightPainter extends CustomPainter {
  const NightPainter({required this.isLit, required this.beside});

  /// Whether this person sits at the fire.
  final bool isLit;

  /// How much of the right the letter covers. The fire is in the middle of the rest.
  final double beside;

  static final _hills = [
    Shape.fill(
      'M0 430L150 372L330 440L520 352L700 430L930 350L1130 440L1300 384L1440 430V600H0Z',
      CampfireLook.farHills,
    ),
    Shape.fill(
      'M0 500L230 440L420 500L640 452L860 506L1100 448L1440 510V640H0Z',
      CampfireLook.hills,
    ),
    Shape.fill(
      'M1180 620L1220 470L1260 620ZM1250 640L1300 430L1350 640ZM1340 630L1390 480L1440 630Z'
      'M150 620L196 460L242 620ZM232 640L268 520L304 640Z',
      CampfireLook.trees,
    ),
    Shape.fill('M0 590C300 540 1100 540 1440 596V900H0Z', CampfireLook.ground),
    Shape.fill(
      'M0 0H130C96 180 108 420 150 640L60 660H0Z',
      CampfireLook.branch,
    ),
    Shape.fill(
      'M90 60C300 6 640 18 980 40C700 50 340 60 110 128Z',
      CampfireLook.branch,
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas
      ..clipRect(all)
      ..drawRect(
        all,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [CampfireLook.skyTop, CampfireLook.skyLow],
            stops: [0, 0.62],
          ).createShader(all),
      );
    final random = Random(4);
    final star = Paint()..color = CampfireLook.ink.withValues(alpha: 0.8);
    for (var n = 0; n < size.width ~/ 60; n++) {
      canvas.drawCircle(
        Offset(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height * 0.42,
        ),
        1 + random.nextDouble() * 1.3,
        star,
      );
    }
    canvas
      ..save()
      ..scale(size.width / 1440, size.height / 900);
    for (final shape in _hills) {
      shape.paint(canvas);
    }
    canvas.restore();
    if (!isLit) return;
    final light = Rect.fromCenter(
      center: Offset((size.width - beside) / 2, size.height * 0.84),
      width: (size.width - beside) * 1.05,
      height: size.height * 0.56,
    );
    canvas.drawOval(
      light,
      Paint()
        ..shader = RadialGradient(
          colors: [
            CampfireLook.glow.withValues(alpha: 0.7),
            CampfireLook.glowEdge.withValues(alpha: 0.35),
            CampfireLook.glowEdge.withValues(alpha: 0),
          ],
          stops: const [0, 0.5, 1],
          transform: _Flat(light),
        ).createShader(light),
    );
  }

  @override
  bool shouldRepaint(NightPainter old) =>
      old.isLit != isLit || old.beside != beside;
}

/// Makes a round gradient as flat as [area].
class _Flat extends GradientTransform {
  const _Flat(this.area);

  final Rect area;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    // The gradient is as round as the shorter side is long.
    final wide = area.width / area.shortestSide;
    final high = area.height / area.shortestSide;
    final middle = area.center;
    return Matrix4.identity()
      ..translateByDouble(middle.dx, middle.dy, 0, 1)
      ..scaleByDouble(wide, high, 1, 1)
      ..translateByDouble(-middle.dx, -middle.dy, 0, 1);
  }
}

/// The big fire. It flickers with [time], and without a change of that it stands still.
class FirePainter extends CustomPainter {
  FirePainter({required this.time, required this.isLit}) : super(repaint: time);

  final ValueNotifier<double> time;

  /// Only embers are left while this person sits at no fire.
  final bool isLit;

  static const size = Size(260, 290);

  static final _logs = [
    for (final log in const ['M50 268L214 232', 'M46 232L210 268']) ...[
      Shape.line(log, CampfireLook.bark, 28),
      Shape.line(log, CampfireLook.wood, 19),
    ],
  ];
  static final _flames = [
    Shape.fill(
      'M130 24C150 78 206 118 202 182C200 230 168 250 130 250C92 250 60 230 58 184'
      'C56 142 84 132 92 92C104 104 108 112 110 124C124 96 130 66 130 24Z',
      CampfireLook.flame[0],
    ),
    Shape.fill(
      'M132 92C142 130 176 146 174 192C172 226 154 246 130 246C106 246 88 226 88 196'
      'C88 170 104 164 110 140C118 150 120 156 122 164C130 146 134 122 132 92Z',
      CampfireLook.flame[1],
    ),
    Shape.fill(
      'M130 164C136 186 150 194 148 214C146 234 140 242 130 242C120 242 112 234 112 216'
      'C112 198 126 190 130 164Z',
      CampfireLook.flame[2],
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / FirePainter.size.width);
    for (final log in _logs) {
      log.paint(canvas);
    }
    final now = time.value;
    for (final (index, flame) in _flames.indexed) {
      final wave = sin(now * (5.2 + index * 1.7) + index);
      final all = isLit ? 1.0 : 0.3;
      canvas
        ..save()
        ..translate(130, 250)
        ..scale(all * (1 - 0.03 * wave), all * (1 + 0.05 * wave))
        ..translate(-130, -250);
      flame.paint(canvas);
      canvas.restore();
    }
    if (!isLit || now == 0) return;
    for (final (index, x) in const [92.0, 170.0, 134.0].indexed) {
      final up = (now / 3.4 + index / 3) % 1;
      canvas.drawCircle(
        Offset(x + 8 * sin(now * 2 + index), 150 - up * 140),
        3.4 - up * 2,
        Paint()..color = CampfireLook.gold.withValues(alpha: 1 - up),
      );
    }
  }

  @override
  bool shouldRepaint(FirePainter old) => old.isLit != isLit;
}

/// Someone in a cloak. Who talks has the eyes and the mouth open.
class Camper extends StatelessWidget {
  const Camper({
    super.key,
    required this.colour,
    required this.isTalking,
    required this.isLeft,
    required this.scale,
  });

  /// The place of the colour of the cloak in [CampfireLook.cloaks].
  final int colour;
  final bool isTalking;

  /// Whether they sit left of the fire, so that the other side of them is dark.
  final bool isLeft;
  final double scale;

  static const size = Size(180, 226);
  static final _made = <(Color, bool, bool), List<Shape>>{};

  static String _round(double x, double y, double wide, double high) =>
      'M${x - wide} ${y}A$wide $high 0 1 1 ${x + wide} $y'
      'A$wide $high 0 1 1 ${x - wide} ${y}Z';

  static List<Shape> _shapes(Color cloak, bool isTalking, bool isLeft) => [
    Shape.fill(
      'M90 8C132 8 146 44 144 84C172 116 178 172 172 222H8C2 172 8 116 36 84C34 44 48 8 90 8Z',
      cloak,
    ),
    Shape.fill(
      isLeft
          ? 'M90 8C48 8 34 44 36 84C8 116 2 172 8 222H68C52 150 58 60 90 8Z'
          : 'M90 8C132 8 146 44 144 84C172 116 178 172 172 222H112C128 150 122 60 90 8Z',
      const Color(0xFF2A1020),
      opacity: 0.34,
    ),
    Shape.fill(
      'M90 28C116 28 124 52 122 78C120 104 106 116 90 116C74 116 60 104 58 78C56 52 64 28 90 28Z',
      CampfireLook.face,
    ),
    for (final x in const [76.0, 104.0])
      Shape.fill(_round(x, 70, 7, isTalking ? 9 : 6), CampfireLook.ink),
    Shape.fill(_round(90, 94, 10, isTalking ? 8 : 2), CampfireLook.mouth),
    Shape.line(
      'M52 150C70 166 110 166 128 150',
      const Color(0xFF2A1020),
      5,
      opacity: 0.5,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final cloak = CampfireLook.cloaks[colour];
    return Drawing(
      _made[(cloak, isTalking, isLeft)] ??= _shapes(cloak, isTalking, isLeft),
      size: size,
      scale: scale,
    );
  }
}

/// The log that people sit on.
class LogPainter extends CustomPainter {
  const LogPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final round = Radius.circular(size.height / 2);
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, round),
        Paint()..color = const Color(0xFF5A3826),
      )
      ..drawCircle(
        Offset(size.width - size.height / 2, size.height / 2),
        size.height / 2,
        Paint()..color = const Color(0xFF8A5A3A),
      )
      ..drawCircle(
        Offset(size.width - size.height / 2, size.height / 2),
        size.height / 4,
        Paint()..color = const Color(0xFF6B4A3A),
      );
  }

  @override
  bool shouldRepaint(LogPainter old) => false;
}

/// A fire far away, which burns if someone sits at it.
class FarFire extends StatelessWidget {
  const FarFire({super.key, required this.isLit, required this.scale});

  final bool isLit;
  final double scale;

  static final _wood = Shape.line(
    'M20 44L50 38M20 38L50 44',
    const Color(0xFF8A5A3A),
    5,
  );
  static final _lit = [
    Shape.fill(
      'M1 40A34 11 0 1 1 69 40A34 11 0 1 1 1 40Z',
      const Color(0xFFFF9A3D),
      opacity: 0.4,
    ),
    _wood,
    Shape.fill(
      'M35 6C44 18 48 24 45 32C43 39 27 39 25 32C23 25 31 20 35 6Z',
      const Color(0xFFFFB84D),
    ),
  ];
  static final _dark = [_wood];

  @override
  Widget build(BuildContext context) =>
      Drawing(isLit ? _lit : _dark, size: const Size(70, 52), scale: scale);
}

/// A lantern on the branch. It is lit while there is something to read.
class Lantern extends StatelessWidget {
  const Lantern({super.key, required this.isFresh, required this.isOpen});

  final bool isFresh;
  final bool isOpen;

  static List<Shape> _shapes(Color glass, double halo) => [
    if (halo > 0) Shape.circle(62, 64, 38, CampfireLook.gold, opacity: halo),
    Shape.line('M62 0V28', CampfireLook.branch, 4),
    Shape.fill('M46 38C46 24 78 24 78 38Z', CampfireLook.lamp),
    Shape.fill('M40 38H84V84H40Z', glass),
    Shape.line('M62 38V84M40 61H84', CampfireLook.lamp, 3),
    Shape.fill('M44 84H80V92H44Z', CampfireLook.lamp),
  ];
  static final _fresh = _shapes(CampfireLook.glassLit, 0.42);
  static final _open = _shapes(CampfireLook.glassOpen, 0.2);
  static final _dark = _shapes(CampfireLook.glassDark, 0);

  @override
  Widget build(BuildContext context) => Drawing(
    isFresh
        ? _fresh
        : isOpen
        ? _open
        : _dark,
    size: const Size(124, 104),
    scale: 0.8,
  );
}

/// The campfire in small, for the settings.
class CampfirePicture extends StatelessWidget {
  const CampfirePicture({super.key});

  static final _shapes = [
    Shape.fill(
      'M0 0H200V110H0Z',
      CampfireLook.skyTop,
      fade: CampfireLook.skyLow,
    ),
    Shape.fill(
      'M0 56L30 44L70 60L110 42L150 58L200 46V110H0Z',
      CampfireLook.farHills,
    ),
    Shape.fill('M0 80C50 72 150 72 200 80V110H0Z', CampfireLook.ground),
    Shape.circle(100, 88, 34, CampfireLook.glow, opacity: 0.3),
    Shape.line('M86 98L114 92M86 92L114 98', CampfireLook.wood, 5),
    Shape.fill(
      'M100 52C106 66 118 74 116 86C114 96 86 96 84 86C82 76 96 70 100 52Z',
      CampfireLook.flame[0],
    ),
    Shape.fill(
      'M100 68C103 76 110 80 108 88C106 94 94 94 92 88C90 82 98 78 100 68Z',
      CampfireLook.flame[1],
    ),
    for (final (x, cloak) in [
      (36.0, CampfireLook.cloaks[0]),
      (64.0, CampfireLook.cloaks[1]),
      (142.0, CampfireLook.cloaks[2]),
    ]) ...[
      Shape.fill(
        'M${x - 13} 102C${x - 13} 82 ${x - 9} 62 $x 62C${x + 9} 62 ${x + 13} 82 ${x + 13} 102Z',
        cloak,
      ),
      Shape.circle(x, 74, 6, CampfireLook.face),
    ],
    for (final (x, glass) in const [
      (30.0, CampfireLook.glassLit),
      (56.0, CampfireLook.glassDark),
      (82.0, CampfireLook.glassLit),
    ]) ...[
      Shape.line('M$x 0V12', CampfireLook.lamp, 2),
      Shape.fill('M${x - 5} 12H${x + 5}V24H${x - 5}Z', glass),
    ],
    Shape.circle(172, 20, 8, CampfireLook.moon),
  ];

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    child: Drawing(_shapes, size: const Size(200, 110)),
  );
}
