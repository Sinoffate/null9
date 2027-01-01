import 'dart:math';

import 'package:flutter/widgets.dart';

import '../drawing.dart';
import '../scene_people.dart';
import 'bridge_look.dart';

Color _darker(Color colour) => Color.lerp(colour, BridgeLook.night, 0.34)!;

/// The crew member that someone is, always the same one. None of them is a human, so that it
/// says nothing about how a person looks.
class CrewMember extends StatelessWidget {
  const CrewMember({
    super.key,
    required this.userId,
    required this.colour,
    required this.scale,
    this.isHeadOnly = false,
    this.hasChair = false,
  });

  /// Decides what kind of being it is.
  final String userId;

  /// The place of the colour in [BridgeLook.crew].
  final int colour;
  final double scale;

  /// For a small picture.
  final bool isHeadOnly;

  /// Whether they sit in the chair in the middle.
  final bool hasChair;

  static const size = Size(120, 112), headSize = Size(120, 76);

  static const _kinds = 5;
  static final _made = <(int, bool, bool), List<Shape>>{};

  @override
  Widget build(BuildContext context) {
    final kind = steadyNumber(userId) % _kinds;
    return Drawing(
      _made[(colour * _kinds + kind, isHeadOnly, hasChair)] ??= [
        if (hasChair) ..._chair,
        if (!isHeadOnly) ..._body(BridgeLook.crew[colour]),
        ..._head(kind, BridgeLook.crew[colour]),
      ],
      size: isHeadOnly ? headSize : size,
      scale: scale,
    );
  }

  static final _chair = [
    Shape.fill(
      'M14 112V36Q14 10 40 10H80Q106 10 106 36V112Z',
      const Color(0xFF6B3B4A),
    ),
    Shape.fill(
      'M22 112V38Q22 18 42 18H78Q98 18 98 38V112Z',
      const Color(0xFF8E4F5E),
    ),
  ];

  static List<Shape> _body(Color colour) => [
    Shape.fill(
      'M16 112C16 84 36 72 60 72C84 72 104 84 104 112Z',
      _darker(colour),
    ),
    Shape.fill('M44 74L60 92L76 74L68 70H52Z', BridgeLook.cream),
    Shape.circle(82, 94, 4, BridgeLook.amber),
  ];

  static List<Shape> _eye(double x, double y, double size) => [
    Shape.circle(x, y, size, const Color(0xFFFFFFFF)),
    Shape.circle(x, y + 1, size * 0.5, BridgeLook.night),
  ];

  static List<Shape> _head(int kind, Color light) {
    final dark = _darker(light);
    return switch (kind) {
      // A space suit.
      0 => [
        Shape.circle(28, 44, 9, dark),
        Shape.circle(92, 44, 9, dark),
        Shape.circle(60, 42, 32, light),
        Shape.fill(
          'M36 38Q36 28 46 26Q60 23 74 26Q84 28 84 38V46Q84 58 60 60Q36 58 36 46Z',
          BridgeLook.night,
        ),
        Shape.line('M44 36Q48 32 56 32', const Color(0xFFFFFFFF), 3.5),
      ],
      // Three eyes and two feelers.
      1 => [
        Shape.line('M46 20Q44 10 36 8M74 20Q76 10 84 8', dark, 4),
        Shape.circle(35, 8, 5, light),
        Shape.circle(85, 8, 5, light),
        Shape.fill(
          'M28 42C28 10 92 10 92 42C92 62 74 76 60 76C46 76 28 62 28 42Z',
          light,
        ),
        ..._eye(42, 40, 7.5),
        ..._eye(60, 36, 7.5),
        ..._eye(78, 40, 7.5),
        Shape.line('M52 60Q60 65 68 60', dark, 3),
      ],
      // A robot.
      2 => [
        Shape.line('M60 20V9', dark, 4),
        Shape.circle(60, 8, 5, BridgeLook.coral),
        Shape.fill('M20 36H100V56H20Z', dark),
        Shape.fill(
          'M38 18H82Q92 18 92 28V62Q92 72 82 72H38Q28 72 28 62V28Q28 18 38 18Z',
          light,
        ),
        Shape.fill(
          'M42 30H78Q84 30 84 36V44Q84 50 78 50H42Q36 50 36 44V36Q36 30 42 30Z',
          BridgeLook.night,
        ),
        Shape.circle(48, 40, 4.5, BridgeLook.mint),
        Shape.circle(72, 40, 4.5, BridgeLook.mint),
        Shape.line('M50 61H70', dark, 4),
      ],
      // Large ears.
      3 => [
        Shape.fill('M32 36L20 4L56 22Z', light),
        Shape.fill('M88 36L100 4L64 22Z', light),
        Shape.fill('M35 30L28 13L48 23Z', dark),
        Shape.fill('M85 30L92 13L72 23Z', dark),
        Shape.fill(
          'M28 42C28 18 92 18 92 42C92 62 70 76 60 76C50 76 28 62 28 42Z',
          light,
        ),
        Shape.fill(
          'M42 58Q60 46 78 58Q70 76 60 76Q50 76 42 58Z',
          BridgeLook.ink,
        ),
        Shape.circle(46, 42, 5, BridgeLook.night),
        Shape.circle(74, 42, 5, BridgeLook.night),
        Shape.fill('M54 57H66L60 64Z', BridgeLook.night),
      ],
      // One large eye.
      _ => [
        Shape.fill(
          'M28 74V44C28 4 92 4 92 44V74Q84 66 76 74Q68 66 60 74Q52 66 44 74Q36 66 28 74Z',
          light,
        ),
        Shape.circle(40, 24, 4, dark),
        Shape.circle(82, 28, 3, dark),
        Shape.circle(60, 42, 17, const Color(0xFFFFFFFF)),
        Shape.circle(60, 43, 9, BridgeLook.night),
        Shape.circle(63, 39, 3, const Color(0xFFFFFFFF)),
      ],
    };
  }
}

/// The desk of a station. While someone talks, its lights go up and down.
class DeskPainter extends CustomPainter {
  DeskPainter({required this.isTalking, required this.isMine, this.time})
    : super(repaint: isTalking ? time : null);

  final bool isTalking;
  final bool isMine;
  final ValueNotifier<double>? time;

  /// How high the part above the name is.
  static const lights = 22.0;

  static const _bars = 9;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final fill = Paint();
    // Wider at the front.
    canvas
      ..drawPath(
        Path()
          ..moveTo(8, 0)
          ..lineTo(width - 8, 0)
          ..lineTo(width, lights)
          ..lineTo(0, lights)
          ..close(),
        fill..color = BridgeLook.deskTop,
      )
      ..drawRRect(
        RRect.fromLTRBAndCorners(
          0,
          lights,
          width,
          height,
          bottomLeft: const Radius.circular(10),
          bottomRight: const Radius.circular(10),
        ),
        fill..color = BridgeLook.desk,
      )
      ..drawRect(
        Rect.fromLTWH(0, lights, width, 3),
        fill
          ..color = isTalking
              ? BridgeLook.amber
              : isMine
              ? BridgeLook.mint
              : BridgeLook.seam,
      );
    final screen = Rect.fromCenter(
      center: Offset(width / 2, lights / 2),
      width: _bars * 6 + 8,
      height: lights - 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(screen, const Radius.circular(3)),
      fill..color = BridgeLook.night,
    );
    final now = time?.value ?? 0;
    for (var n = 0; n < _bars; n++) {
      final high = isTalking
          ? 4 + 9 * (0.5 + 0.5 * sin(now * 7 + n * 1.7)) * (n.isEven ? 1 : 0.7)
          : 2.0;
      canvas.drawRect(
        Rect.fromLTWH(
          screen.left + 5 + n * 6,
          screen.bottom - 2 - high,
          4,
          high,
        ),
        fill..color = isTalking ? BridgeLook.amber : BridgeLook.deskTop,
      );
    }
    for (final (x, colour) in [
      if (width > 104) (18.0, BridgeLook.coral),
      if (width > 124) (28.0, BridgeLook.mint),
      if (width > 124) (width - 28, BridgeLook.cream),
      if (width > 104) (width - 18, BridgeLook.amber),
    ]) {
      canvas.drawCircle(Offset(x, lights / 2), 3, fill..color = colour);
    }
  }

  @override
  bool shouldRepaint(DeskPainter old) =>
      isTalking != old.isTalking || isMine != old.isMine || time != old.time;
}

/// The wall and the floor of the bridge.
class RoomPainter extends CustomPainter {
  const RoomPainter({required this.floorAt});

  /// Where the floor begins, from the top.
  final double floorAt;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final wall = Rect.fromLTWH(0, 0, width, floorAt);
    final fill = Paint();
    canvas.drawRect(Offset.zero & size, Paint()..color = BridgeLook.floor);
    canvas.drawRect(
      wall,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [BridgeLook.wallLow, BridgeLook.wall],
        ).createShader(wall),
    );
    // Ribs that lean towards the middle, as in a round room.
    final seam = Paint()
      ..color = BridgeLook.seam
      ..strokeWidth = 3;
    for (var n = -5; n <= 5; n++) {
      if (n == 0) continue;
      final low = width / 2 + n * width / 10;
      canvas.drawLine(
        Offset(low - n * width / 60, 0),
        Offset(low, floorAt),
        seam,
      );
    }
    for (final y in [0.32, 0.74]) {
      canvas.drawLine(
        Offset(0, floorAt * y),
        Offset(width, floorAt * y),
        seam..strokeWidth = 2,
      );
    }
    // A row of lights where the wall ends.
    canvas.drawRect(
      Rect.fromLTWH(0, floorAt - 5, width, 5),
      fill..color = BridgeLook.panel,
    );
    for (var x = 14.0; x < width; x += 46) {
      canvas.drawRect(
        Rect.fromLTWH(x, floorAt - 4, 18, 3),
        fill..color = BridgeLook.mint.withValues(alpha: 0.55),
      );
    }
    // Rings on the floor around the chair in the middle.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = BridgeLook.wallLow;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, floorAt, width, height));
    for (final part in [0.35, 0.6, 0.85, 1.1]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(width / 2, height),
          width: width * part,
          height: (height - floorAt) * 2 * part,
        ),
        ring,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(RoomPainter old) => floorAt != old.floorAt;
}

/// What is outside: stars, and a planet. The stars come closer while [time] goes by.
class SpacePainter extends CustomPainter {
  SpacePainter(this.time) : super(repaint: time);

  final ValueNotifier<double> time;

  static final List<({double angle, double far, double size})> _stars = () {
    final random = Random(23);
    return [
      for (var n = 0; n < 70; n++)
        (
          angle: random.nextDouble() * 2 * pi,
          far: random.nextDouble(),
          size: 0.8 + random.nextDouble() * 1.5,
        ),
    ];
  }();

  static final _planet = [
    Shape.fill(
      'M0 60A60 60 0 0 1 120 60A60 60 0 0 1 0 60Z',
      BridgeLook.planet,
      fade: BridgeLook.planetLow,
    ),
    Shape.line(
      'M8 44Q50 58 110 34M4 74Q60 90 116 66',
      BridgeLook.night,
      5,
      opacity: 0.25,
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(BridgeLook.space, BlendMode.src);
    final middle = size.center(Offset.zero);
    final reach = middle.distance;
    final star = Paint();
    for (final (:angle, :far, size: dot) in _stars) {
      final at = (far + time.value * 0.02) % 1;
      canvas.drawCircle(
        middle + Offset.fromDirection(angle, reach * (0.08 + 0.92 * at)),
        dot * (0.4 + at),
        star..color = BridgeLook.ink.withValues(alpha: 0.25 + 0.65 * at),
      );
    }
    final scale = size.shortestSide / 260;
    canvas
      ..translate(size.width - 175 * scale, size.height - 135 * scale)
      ..scale(scale);
    // The ring goes around the planet: first the half behind it, then the one in front.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..color = BridgeLook.cream.withValues(alpha: 0.85);
    void half(double from) => canvas
      ..save()
      ..translate(60, 60)
      ..rotate(-0.32)
      ..drawArc(
        Rect.fromCenter(center: Offset.zero, width: 190, height: 44),
        from,
        pi,
        false,
        ring,
      )
      ..restore();
    half(pi);
    for (final shape in _planet) {
      shape.paint(canvas);
    }
    half(0);
  }

  @override
  bool shouldRepaint(SpacePainter old) => time != old.time;
}
