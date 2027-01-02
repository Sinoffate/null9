import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../interfaces/scene_motion.dart';
import '../theme/palette.dart';
import 'season.dart';
import 'season_watch.dart';

/// Messages with today's season behind them, if the person wants one. Nothing but the
/// messages belongs in [child]: titles, lists, windows and the place to write stay plain.
class SeasonBehind extends StatelessWidget {
  const SeasonBehind({super.key, this.isOff = false, required this.child});

  /// For messages that stand beside something that moves already, such as a stream.
  final bool isOff;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final watch = isOff ? null : SeasonScope.maybeOf(context);
    return SeasonLayer(
      season: watch?.season,
      isResting: watch?.isResting ?? false,
      child: child,
    );
  }
}

/// [season] behind [child].
class SeasonLayer extends StatelessWidget {
  const SeasonLayer({
    super.key,
    required this.season,
    this.isResting = false,
    required this.child,
  });

  /// Null for none.
  final Season? season;

  /// Whether it stands still.
  final bool isResting;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // Something is always here, so that [child] keeps its state on the day it begins.
      switch (season) {
        final season? when mayShowSeasons(context) => IgnorePointer(
          child: RepaintBoundary(
            child: ClipRect(
              child: SceneMotion(
                key: ValueKey(season),
                isLively: !isResting,
                step: stepOf(season),
                builder: (context, time) => CustomPaint(
                  painter: SeasonPainter(
                    season,
                    context.palette.seasons[season]!,
                    time,
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
        ),
        _ => const SizedBox.expand(),
      },
      child,
    ],
  );
}

/// False for people whose system asks for less motion or more contrast.
bool mayShowSeasons(BuildContext context) =>
    !MediaQuery.disableAnimationsOf(context) &&
    !MediaQuery.highContrastOf(context);

/// The time between two pictures. Each one makes the whole window draw again, and what falls
/// does so too slowly to need more.
Duration stepOf(Season season) => season == Season.fireworks
    ? SceneMotion.usual
    : const Duration(milliseconds: 80);

/// Draws a season at a moment.
///
/// It uses only [colours], solid or fading into what is behind. That is what keeps text
/// readable on it, see `Palette.seasons`.
class SeasonPainter extends CustomPainter {
  SeasonPainter(this.season, this.colours, this.time) : super(repaint: time);

  final Season season;
  final List<Color> colours;

  /// In seconds.
  final ValueNotifier<double> time;

  @override
  bool shouldRepaint(SeasonPainter old) =>
      old.season != season || old.colours != colours || old.time != time;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paints = [for (final colour in colours) Paint()..color = colour];
    switch (season) {
      case Season.snow:
        for (final one in _falling(size, every: 9500, most: 90)) {
          canvas.drawCircle(one.at, 1.5 + 4.5 * one.nearness, paints.first);
        }
      case Season.leaves:
        _drop(canvas, _leaf, paints, _falling(size, every: 14000, most: 60));
      case Season.petals:
        _drop(canvas, _petal, paints, _falling(size, every: 14000, most: 60));
      case Season.fireworks:
        for (final one in fireworksAt(time.value, size)) {
          _burst(canvas, one);
        }
    }
  }

  void _drop(
    Canvas canvas,
    Path shape,
    List<Paint> paints,
    Iterable<_Falling> all,
  ) {
    for (final one in all) {
      canvas
        ..save()
        ..translate(one.at.dx, one.at.dy)
        ..rotate(one.turn)
        ..scale(18 + 12 * one.nearness)
        ..drawPath(shape, paints[one.number % paints.length])
        ..restore();
    }
  }

  /// What falls now, one for so many dots of the picture.
  Iterable<_Falling> _falling(
    Size size, {
    required double every,
    required int most,
  }) sync* {
    final count = min(size.width * size.height / every, most).ceil();
    // The same ones each time.
    final random = Random(9);
    const edge = 24.0;
    final height = size.height + 2 * edge;
    for (var number = 0; number < count; number++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * height;
      final nearness = pow(random.nextDouble(), 2).toDouble();
      final phase = random.nextDouble() * 2 * pi;
      final sway = 6 + 14 * random.nextDouble();
      final pace = 0.25 + 0.35 * random.nextDouble();
      final side = random.nextBool() ? 1 : -1;
      yield (
        number: number,
        // What is nearer looks larger and faster.
        at: Offset(
          x + sway * sin(time.value * pace + phase),
          (y + time.value * (10 + 12 * nearness)) % height - edge,
        ),
        nearness: nearness,
        turn: phase + side * time.value * pace * 0.8,
      );
    }
  }

  static void _rays(Canvas canvas, Firework one, int from, Paint paint) {
    for (var ray = from; ray < 24; ray += 2) {
      final way = Offset.fromDirection(ray * pi / 12);
      // Every other one is shorter.
      final end = one.radius * (ray.isEven ? 1 : 0.78);
      canvas.drawLine(
        one.centre + way * (end * 0.3),
        one.centre + way * end,
        paint,
      );
    }
  }

  void _burst(Canvas canvas, Firework one) {
    for (final (from, colour) in colours.indexed) {
      _rays(
        canvas,
        one,
        from,
        Paint()
          ..color = colour.withValues(alpha: one.strength)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  /// One unit long.
  static final _leaf = Path()
    ..moveTo(0, -0.5)
    ..quadraticBezierTo(0.5, -0.1, 0, 0.5)
    ..quadraticBezierTo(-0.5, -0.1, 0, -0.5)
    ..close();

  /// The same, with a notch at the top.
  static final _petal = Path()
    ..moveTo(0, 0.4)
    ..cubicTo(-0.45, 0.15, -0.35, -0.35, -0.14, -0.4)
    ..lineTo(0, -0.22)
    ..lineTo(0.14, -0.4)
    ..cubicTo(0.35, -0.35, 0.45, 0.15, 0, 0.4)
    ..close();
}

typedef _Falling = ({int number, Offset at, double nearness, double turn});

/// One of the fireworks at a moment. Its [strength] is from 0 to 1.
typedef Firework = ({Offset centre, double radius, double strength});

/// How long one grows, and then fades. It must never flash: some people get a seizure from
/// light that changes quickly, and the limit is three times a second.
const fireworkGrows = 2.0, fireworkFades = 3.0;

/// The time from one to the next. More than half of how long one lasts, so that there are
/// never more than two.
const fireworkEvery = 3.5;

/// The fireworks that are in the picture at [time], in seconds.
List<Firework> fireworksAt(double time, Size size) => [
  for (
    var number = max(
      0,
      ((time - fireworkGrows - fireworkFades) / fireworkEvery).floor() + 1,
    );
    number * fireworkEvery <= time;
    number++
  )
    _firework(number, time - number * fireworkEvery, size),
];

Firework _firework(int number, double age, Size size) {
  final random = Random(number);
  final growth = Curves.easeOutSine.transform(min(age / fireworkGrows, 1));
  final fading = max(0.0, (age - fireworkGrows) / fireworkFades);
  // Beside the one before it.
  final side = number.isEven ? 0.08 : 0.55;
  return (
    centre: Offset(
      size.width * (side + 0.37 * random.nextDouble()),
      size.height * (0.15 + 0.5 * random.nextDouble()),
    ),
    radius: growth * (min(size.width, size.height) * 0.28).clamp(40.0, 150.0),
    // It also comes slowly.
    strength: (min(age / 0.8, 1.0) * (1 - fading)).clamp(0.0, 1.0),
  );
}
