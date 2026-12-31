import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../drawing.dart';
import '../scene_people.dart';
import 'arcade_look.dart';

/// The wall and the carpet behind one row of machines.
class HallPainter extends CustomPainter {
  const HallPainter({required this.floor, required this.seed});

  /// How high the carpet is.
  final double floor;

  /// Lets the carpet of each row look different.
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = size.height - floor;
    final wall = Rect.fromLTRB(0, 0, size.width, edge);
    final fill = Paint();
    canvas
      ..drawRect(
        wall,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [ArcadeLook.wall, ArcadeLook.wallLow],
          ).createShader(wall),
      )
      ..drawRect(
        Rect.fromLTRB(0, edge, size.width, size.height),
        fill..color = ArcadeLook.carpet,
      )
      ..drawRect(
        Rect.fromLTRB(0, max(0, edge - 6), size.width, edge),
        fill..color = ArcadeLook.seam,
      )
      ..save()
      ..clipRect(Rect.fromLTRB(0, edge, size.width, size.height));
    final random = Random(seed);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // Scraps on a loose grid, so that none lie on each other.
    for (var x = 14.0; x < size.width; x += 46) {
      for (var y = edge + 14; y < size.height + 10; y += 30) {
        final at = Offset(
          x + random.nextDouble() * 22,
          y + random.nextDouble() * 12,
        );
        final colour =
            ArcadeLook.scraps[random.nextInt(ArcadeLook.scraps.length)];
        canvas
          ..save()
          ..translate(at.dx, at.dy)
          ..rotate(random.nextDouble() * pi);
        switch (random.nextInt(4)) {
          case 0:
            canvas.drawCircle(Offset.zero, 4, fill..color = colour);
          case 1:
            canvas.drawLine(
              const Offset(-8, 0),
              const Offset(8, 0),
              line..color = colour,
            );
          case 2:
            canvas.drawPath(
              Path()
                ..moveTo(-10, 0)
                ..quadraticBezierTo(-5, -8, 0, 0)
                ..quadraticBezierTo(5, 8, 10, 0),
              line..color = colour,
            );
          case _:
            canvas.drawPath(
              Path()
                ..moveTo(0, -6)
                ..lineTo(6, 5)
                ..lineTo(-6, 5)
                ..close(),
              fill..color = colour,
            );
        }
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(HallPainter old) => old.floor != floor || old.seed != seed;
}

/// Where the parts of a machine are, from its top. The rest below is its foot.
@immutable
class MachineParts {
  const MachineParts({
    required this.sign,
    required this.screen,
    required this.desk,
    required this.foot,
  });

  final double sign;
  final double screen;
  final double desk;
  final double foot;

  double get height => sign + screen + desk + foot;

  @override
  bool operator ==(Object other) =>
      other is MachineParts &&
      other.sign == sign &&
      other.screen == screen &&
      other.desk == desk &&
      other.foot == foot;

  @override
  int get hashCode => Object.hash(sign, screen, desk, foot);
}

/// The case of a machine. Its name, what is on the glass and its button are not part of it.
class MachinePainter extends CustomPainter {
  const MachinePainter({
    required this.parts,
    required this.colour,
    required this.isLit,
  });

  final MachineParts parts;
  final Color colour;

  /// Whether someone is at it.
  final bool isLit;

  /// How far the case stands back behind the sign and the desk.
  static const inset = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final MachineParts(:sign, :screen, :desk) = parts;
    final width = size.width;
    final fill = Paint();
    final dark = Color.lerp(colour, ArcadeLook.night, 0.45)!;
    void box(Rect rect, double radius, Color colour) => canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      fill..color = colour,
    );
    box(Rect.fromLTRB(inset, sign / 2, width - inset, size.height), 6, dark);
    box(
      Rect.fromLTRB(inset + 7, sign / 2, width - inset - 7, size.height - 6),
      4,
      colour,
    );
    // The glass, in a dark frame.
    box(
      Rect.fromLTRB(inset + 7, sign - 2, width - inset - 7, sign + screen + 2),
      4,
      ArcadeLook.night,
    );
    // The desk stands out towards the people.
    canvas.drawPath(
      Path()
        ..moveTo(inset, sign + screen)
        ..lineTo(width - inset, sign + screen)
        ..lineTo(width, sign + screen + 12)
        ..lineTo(width, sign + screen + desk)
        ..lineTo(0, sign + screen + desk)
        ..lineTo(0, sign + screen + 12)
        ..close(),
      fill..color = dark,
    );
    // Two slots for coins, where the foot is high enough.
    if (parts.foot > 50) {
      final top = sign + screen + desk + 12;
      final door = Rect.fromLTWH(width / 2 - 34, top, 68, 32);
      box(door, 4, dark);
      for (final x in const [-16.0, 16.0]) {
        box(
          Rect.fromCenter(
            center: door.center.translate(x, 0),
            width: 16,
            height: 20,
          ),
          3,
          ArcadeLook.night,
        );
        box(
          Rect.fromCenter(
            center: door.center.translate(x, -2),
            width: 3,
            height: 10,
          ),
          1,
          ArcadeLook.lamp,
        );
      }
    }
    // The sign last, over the top of the case.
    box(Rect.fromLTWH(0, 0, width, sign), 7, dark);
    box(
      Rect.fromLTWH(4, 4, width - 8, sign - 8),
      4,
      isLit ? colour : Color.lerp(colour, ArcadeLook.night, 0.3)!,
    );
  }

  @override
  bool shouldRepaint(MachinePainter old) =>
      old.parts != parts || old.colour != colour || old.isLit != isLit;
}

/// Lamps around the sign of the machine that this person is at. Every third is lit, and
/// they go round as time goes by.
class LampsPainter extends CustomPainter {
  LampsPainter({required this.time}) : super(repaint: time);

  final ValueNotifier<double> time;

  /// Where the lamps are, which only changes with the size.
  List<Offset> _lamps = const [];
  Size? _size;

  static List<Offset> _placesOn(Size size) {
    final edge = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(2),
          const Radius.circular(6),
        ),
      );
    final way = edge.computeMetrics().single;
    final count = way.length ~/ 45 * 3;
    return [
      for (var n = 0; n < count; n++)
        way.getTangentForOffset(way.length * n / count)!.position,
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size != _size) {
      _lamps = _placesOn(size);
      _size = size;
    }
    final fill = Paint();
    final step = (time.value * 3).floor();
    for (final (n, at) in _lamps.indexed) {
      final isLit = (n - step) % 3 == 0;
      canvas.drawCircle(
        at,
        isLit ? 3.2 : 2.4,
        fill..color = isLit ? ArcadeLook.lamp : ArcadeLook.metal,
      );
    }
  }

  @override
  bool shouldRepaint(LampsPainter old) => old.time != time;
}

/// What stands on the glass of a machine behind the words: a landscape of plain shapes,
/// faint enough to read on.
class IdlePainter extends CustomPainter {
  const IdlePainter({required this.kind});

  final int kind;

  static const _kinds = 4;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    final faint = Paint()..color = ArcadeLook.glow.withValues(alpha: 0.13);
    final line = Paint()
      ..color = ArcadeLook.glow.withValues(alpha: 0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final Size(:width, :height) = size;
    switch (kind % _kinds) {
      case 0:
        // Hills under a moon.
        canvas.drawCircle(Offset(width * 0.8, height * 0.3), 14, faint);
        for (final (from, tall) in const [
          (-0.1, 0.5),
          (0.3, 0.35),
          (0.6, 0.6),
        ]) {
          canvas.drawPath(
            Path()
              ..moveTo(width * from, height)
              ..quadraticBezierTo(
                width * (from + 0.28),
                height * (1 - tall * 1.4),
                width * (from + 0.56),
                height,
              ),
            faint,
          );
        }
      case 1:
        // A road that runs to the horizon.
        final far = height * 0.55;
        canvas.drawLine(Offset(0, far), Offset(width, far), line);
        for (var n = -4; n <= 4; n++) {
          canvas.drawLine(
            Offset(width / 2 + n * width * 0.03, far),
            Offset(width / 2 + n * width * 0.24, height),
            line,
          );
        }
      case 2:
        // Rain of short lines.
        final random = Random(4);
        for (var n = 0; n < width ~/ 9; n++) {
          final at = Offset(
            random.nextDouble() * width,
            random.nextDouble() * height,
          );
          canvas.drawLine(at, at.translate(-4, 11), line);
        }
      case _:
        // Rings in water.
        for (var n = 1; n < 6; n++) {
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(width * 0.7, height * 0.8),
              width: n * width * 0.2,
              height: n * height * 0.22,
            ),
            line,
          );
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(IdlePainter old) => old.kind != kind;
}

/// Someone at a machine. The account decides what they wear, so it is the same for everybody.
class Player extends StatelessWidget {
  const Player({
    super.key,
    required this.userId,
    required this.colour,
    required this.isTalking,
    required this.isMe,
    required this.scale,
  });

  final String userId;

  /// The place of the colour in [ArcadeLook.people].
  final int colour;
  final bool isTalking;
  final bool isMe;
  final double scale;

  static const size = Size(100, 150);

  static const _hats = 5;
  static final _made = <(int, int, bool, bool), List<Shape>>{};

  static List<Shape> _shapes(
    int colour,
    int hat, {
    required bool isTalking,
    required bool isMe,
  }) {
    const night = ArcadeLook.night;
    final skin = ArcadeLook.people[colour];
    final shirt = isMe
        ? ArcadeLook.ink
        : Color.lerp(skin, const Color(0xFF26313A), 0.55)!;
    final cloth = Color.lerp(skin, night, 0.35)!;
    return [
      Shape.fill('M32 112H47V142H32ZM53 112H68V142H53Z', ArcadeLook.metal),
      Shape.fill('M26 140H47V149H22Q22 142 26 140Z', night),
      Shape.fill('M53 140H74Q78 142 78 149H53Z', night),
      // Arms, then the shirt over them.
      Shape.line('M29 84L17 106M71 84L83 106', skin, 11),
      Shape.fill('M36 72H64Q78 72 78 88L74 118H26L22 88Q22 72 36 72Z', shirt),
      if (isMe) Shape.fill('M24 92H76L75 102H25Z', ArcadeLook.lamp),
      // A round head with a plain face.
      Shape.fill(
        'M50 14C74 14 80 30 80 46C80 64 68 76 50 76C32 76 20 64 20 46'
        'C20 30 26 14 50 14Z',
        skin,
      ),
      Shape.circle(39, 46, 5, night),
      Shape.circle(61, 46, 5, night),
      if (isTalking)
        Shape.fill('M41 57H59Q59 69 50 69Q41 69 41 57Z', night)
      else
        Shape.line('M43 60Q50 64 57 60', night, 3),
      ...switch (hat) {
        // A cap.
        0 => [
          Shape.fill('M21 36C22 14 36 8 50 8C66 8 78 16 79 36Z', cloth),
          Shape.fill('M50 30H94Q96 38 90 39H50Z', cloth),
        ],
        // Headphones.
        1 => [
          Shape.line('M19 46C16 4 84 4 81 46', cloth, 6),
          Shape.fill('M11 38H23V58H11ZM77 38H89V58H77Z', cloth),
        ],
        // A woolly hat.
        2 => [
          Shape.fill('M22 34C22 14 36 8 50 8C64 8 78 14 78 34Z', cloth),
          Shape.fill('M18 28H82V38H18Z', Color.lerp(cloth, night, 0.3)!),
          Shape.circle(50, 7, 6, Color.lerp(cloth, night, 0.3)!),
        ],
        // A tuft of hair.
        3 => [
          Shape.fill(
            'M24 30C28 8 40 14 42 3C50 12 58 0 62 10C74 8 76 20 77 31'
            'C62 20 40 20 24 30Z',
            cloth,
          ),
        ],
        // A headband with a bow.
        _ => [
          Shape.line('M23 32Q50 18 77 32', cloth, 7),
          Shape.fill('M66 24L86 12V34ZM66 24L48 10V32Z', cloth),
        ],
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hat = steadyNumber(userId) ~/ 11 % _hats;
    return Drawing(
      _made[(colour, hat, isTalking, isMe)] ??= _shapes(
        colour,
        hat,
        isTalking: isTalking,
        isMe: isMe,
      ),
      size: size,
      scale: scale,
    );
  }
}

/// The hall in small, for the settings.
class ArcadePicture extends StatelessWidget {
  const ArcadePicture({super.key});

  static final _shapes = [
    Shape.fill('M0 0H200V84H0Z', ArcadeLook.wall, fade: ArcadeLook.wallLow),
    Shape.fill('M0 84H200V110H0Z', ArcadeLook.carpet),
    for (final (x, y, n) in const [
      (12.0, 100.0, 0),
      (64.0, 92.0, 1),
      (92.0, 104.0, 2),
      (134.0, 94.0, 3),
      (186.0, 102.0, 0),
    ])
      Shape.circle(x, y, 3, ArcadeLook.scraps[n]),
    for (final (x, n) in const [(14.0, 1), (76.0, 0), (138.0, 2)]) ...[
      Shape.fill('M${x + 3} 18H${x + 45}V92H${x + 3}Z', ArcadeLook.cabinets[n]),
      Shape.fill('M$x 12H${x + 48}V25H${x}Z', ArcadeLook.cabinets[n]),
      Shape.line('M${x + 10} 18.5H${x + 38}', ArcadeLook.ink, 3),
      Shape.fill('M${x + 7} 29H${x + 41}V56H${x + 7}Z', ArcadeLook.glass),
      Shape.fill('M$x 60H${x + 48}V69H${x}Z', ArcadeLook.night),
      Shape.circle(x + 12, 64.5, 2.5, ArcadeLook.lamp),
      Shape.circle(x + 36, 64.5, 2.5, ArcadeLook.glow),
    ],
    Shape.fill('M85 53L93 42L99 48L106 38L115 53Z', ArcadeLook.glow),
    for (final (x, n) in const [(66.0, 0), (134.0, 1), (170.0, 4)]) ...[
      Shape.fill('M${x - 7} 84H${x + 7}V102H${x - 7}Z', ArcadeLook.people[n]),
      Shape.circle(x, 77, 9, ArcadeLook.people[n]),
      Shape.circle(x - 3, 76, 1.6, ArcadeLook.night),
      Shape.circle(x + 3, 76, 1.6, ArcadeLook.night),
    ],
  ];

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    child: Drawing(_shapes, size: const Size(200, 110)),
  );
}
