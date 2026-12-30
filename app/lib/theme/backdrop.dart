import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'palette.dart';
import 'raised_border.dart';
import 'theme_picture.dart';

/// The drawing of a theme, behind [child].
///
/// It stands still, so that it costs nothing while a game runs. It is left out for people
/// whose system asks for more contrast.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child, this.isSmall = false});

  final Widget child;

  /// For a preview, which needs no large picture.
  final bool isSmall;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // One shape of the tree for every theme, so that [child] keeps its state when someone
    // tries another one.
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: BackdropArt(palette, isSmall: isSmall)),
        child,
        if (palette.look.corners == Corners.raised)
          const IgnorePointer(
            child: DecoratedBox(
              decoration: ShapeDecoration(shape: RaisedBorder(isSunken: true)),
            ),
          ),
      ],
    );
  }
}

/// Only the drawing or the picture of a theme, which can be another one than the app has.
class BackdropArt extends StatelessWidget {
  const BackdropArt(this.palette, {super.key, this.isSmall = false});

  final Palette palette;

  /// For a preview, which needs no large picture.
  final bool isSmall;

  @override
  Widget build(BuildContext context) {
    final look = palette.look;
    if (!look.hasBackdrop || MediaQuery.highContrastOf(context)) {
      return const SizedBox.expand();
    }
    if (look.picture case final picture?) {
      return Image(
        image: ThemePictureImage(picture, isSmall: isSmall),
        fit: BoxFit.cover,
        // The background, over the picture. That is what keeps text readable on it.
        color: palette.main.withValues(alpha: 1 - palette.pictureStrength),
        colorBlendMode: BlendMode.srcOver,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => StillScene(
        painter: ScenePainter(palette),
        ground: palette.main,
        size: box.biggest,
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
    );
  }
}

/// Draws a scene once, and from then on shows the picture of it.
///
/// A scene is hundreds of shapes. Without this, the graphics card or the processor draws
/// all of them again whenever anything in the window changes.
class StillScene extends StatefulWidget {
  const StillScene({
    super.key,
    required this.painter,
    required this.ground,
    required this.size,
    required this.pixelRatio,
  });

  final CustomPainter painter;

  /// The colour below everything that [painter] draws.
  final Color ground;
  final Size size;
  final double pixelRatio;

  /// No picture is made for each step while someone drags the edge of the window.
  static const patience = Duration(milliseconds: 300);

  @override
  State<StillScene> createState() => _StillSceneState();
}

class _StillSceneState extends State<StillScene> {
  Timer? _waiting;

  /// The scene as [widget] has it. Null until it is ready.
  ui.Image? _picture;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void didUpdateWidget(StillScene old) {
    super.didUpdateWidget(old);
    if (widget.size == old.size &&
        widget.ground == old.ground &&
        widget.pixelRatio == old.pixelRatio &&
        !widget.painter.shouldRepaint(old.painter)) {
      return;
    }
    _picture?.dispose();
    _picture = null;
    _begin();
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _picture?.dispose();
    super.dispose();
  }

  void _begin() {
    _waiting?.cancel();
    _waiting = widget.size.isEmpty
        ? null
        : Timer(StillScene.patience, () => unawaited(_draw()));
  }

  Future<void> _draw() async {
    final StillScene(:painter, :ground, :size, :pixelRatio) = widget;
    final waiting = _waiting;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..drawColor(ground, BlendMode.src)
      ..scale(pixelRatio);
    painter.paint(canvas, size);
    final drawing = recorder.endRecording();
    final ui.Image picture;
    try {
      picture = await drawing.toImage(
        (size.width * pixelRatio).ceil(),
        (size.height * pixelRatio).ceil(),
      );
    } on Exception {
      // It is too large for this device, which then goes on drawing the shapes.
      return;
    } finally {
      drawing.dispose();
    }
    if (!mounted || _waiting != waiting) return picture.dispose();
    setState(() => _picture = picture);
  }

  @override
  Widget build(BuildContext context) => switch (_picture) {
    final picture? => RawImage(
      image: picture,
      width: widget.size.width,
      height: widget.size.height,
      scale: widget.pixelRatio,
      fit: BoxFit.none,
      alignment: Alignment.topLeft,
      filterQuality: FilterQuality.none,
    ),
    null => CustomPaint(painter: widget.painter, size: widget.size),
  };
}

/// Draws the scene of a theme from lines and shapes.
///
/// It uses only [Palette.art] and [Palette.artAccent], solid or partly see-through over
/// [Palette.main]. That is what keeps text readable on it, so it must not use any other
/// colour, nor a blend mode that makes colours brighter.
class ScenePainter extends CustomPainter {
  ScenePainter(this.palette);

  final Palette palette;

  @override
  bool shouldRepaint(ScenePainter oldDelegate) =>
      oldDelegate.palette.look != palette.look;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    // The same picture every time.
    final random = Random(9);
    switch (palette.look.scene) {
      case Scene.none:
        break;
      case Scene.grid:
        _grid(canvas, size);
      case Scene.rain:
        _rain(canvas, size, random);
      case Scene.stars:
        _stars(canvas, size, random);
      case Scene.city:
        _city(canvas, size, random);
      case Scene.aurora:
        _aurora(canvas, size, random);
      case Scene.embers:
        _embers(canvas, size, random);
      case Scene.waves:
        _waves(canvas, size, random);
      case Scene.petals:
        _petals(canvas, size, random);
      case Scene.contours:
        _contours(canvas, size);
      case Scene.peaks:
        _peaks(canvas, size, random);
    }
    canvas.restore();
  }

  Color _art(double strength) => palette.art.withValues(alpha: strength);
  Color _accent(double strength) =>
      palette.artAccent.withValues(alpha: strength);

  Paint _fill(Color colour) => Paint()..color = colour;
  Paint _stroke(Color colour, double width) => Paint()
    ..color = colour
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  /// From [top] to [bottom] of [area].
  Paint _fade(Rect area, Color top, Color bottom) => Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [top, bottom],
    ).createShader(area);

  void _glow(Canvas canvas, Offset centre, double radius, Color colour) =>
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [colour, colour.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: centre, radius: radius)),
      );

  /// A striped sun over a floor of lines.
  void _grid(Canvas canvas, Size size) {
    final horizon = size.height * 0.66;
    final floor = Rect.fromLTRB(0, horizon, size.width, size.height);
    final radius = min(size.width * 0.26, size.height * 0.3);
    final centre = Offset(size.width * 0.62, horizon - radius * 0.25);
    _glow(canvas, centre, radius * 2, _art(0.5));
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, horizon));
    final sun = Path()
      ..addOval(Rect.fromCircle(center: centre, radius: radius));
    final stripes = Path();
    for (var n = 0; n < 7; n++) {
      final y = centre.dy - radius * 0.35 + n * radius * 0.2;
      stripes.addRect(
        Rect.fromLTWH(0, y, size.width, radius * (0.02 + n * 0.015)),
      );
    }
    canvas
      ..drawPath(
        Path.combine(PathOperation.difference, sun, stripes),
        _fade(
          Rect.fromCircle(center: centre, radius: radius),
          _art(1),
          _art(0.5),
        ),
      )
      ..restore()
      ..drawRect(floor, _fade(floor, _art(0.28), _art(0.04)));
    final line = _stroke(_accent(0.8), 1.2);
    for (var n = 0; n < 12; n++) {
      final y = horizon + floor.height * pow(n / 11, 2.2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    final step = max(size.width / 22, 28.0);
    for (var n = -40; n <= 40; n++) {
      canvas.drawLine(
        Offset(size.width * 0.62 + n * step, horizon),
        Offset(size.width * 0.62 + n * step * 6, size.height),
        line,
      );
    }
  }

  /// Columns of signs that fade out upwards.
  void _rain(Canvas canvas, Size size, Random random) {
    const signs = '0123456789<>/=+*#{}[]nullhybrid';
    const step = 18.0;
    for (var x = 6.0; x < size.width; x += 22) {
      final length = 6 + random.nextInt(18);
      final end = random.nextDouble() * (size.height + 160);
      final strength = 0.55 + random.nextDouble() * 0.45;
      for (var n = 0; n < length; n++) {
        final y = end - n * step;
        final sign = signs[random.nextInt(signs.length)];
        if (y < -step || y > size.height) continue;
        final text = TextPainter(
          text: TextSpan(
            text: sign,
            style: TextStyle(
              fontFamily: Palette.codeFont,
              fontSize: 15,
              color: n == 0
                  ? _accent(strength)
                  : _art(strength * (1 - n / length)),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text
          ..paint(canvas, Offset(x, y))
          ..dispose();
      }
    }
  }

  void _dots(Canvas canvas, Size size, Random random, double every) {
    final count = min(size.width * size.height / every, 1500).round();
    for (var n = 0; n < count; n++) {
      final at = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      final strength = 0.3 + random.nextDouble() * 0.7;
      canvas.drawCircle(
        at,
        0.7 + pow(random.nextDouble(), 4) * 1.8,
        _fill(n % 5 == 0 ? _accent(strength) : _art(strength)),
      );
    }
  }

  /// A planet with a ring among stars.
  void _stars(Canvas canvas, Size size, Random random) {
    final reach = min(size.width, size.height);
    _glow(
      canvas,
      Offset(size.width * 0.15, size.height * 0.85),
      reach * 0.9,
      _art(0.45),
    );
    _glow(
      canvas,
      Offset(size.width * 0.75, size.height * 0.15),
      reach * 0.7,
      _accent(0.35),
    );
    _dots(canvas, size, random, 2600);
    final centre = Offset(size.width * 0.76, size.height * 0.32);
    final radius = reach * 0.15;
    final ball = Rect.fromCircle(center: centre, radius: radius);
    final ring = Rect.fromCenter(
      center: Offset.zero,
      width: radius * 3.4,
      height: radius * 0.8,
    );
    void rings(double from, double sweep, double strength) {
      canvas
        ..save()
        ..translate(centre.dx, centre.dy)
        ..rotate(-0.35);
      for (final (grow, width) in [(0.0, 3.0), (radius * 0.28, 1.4)]) {
        canvas.drawArc(
          ring.inflate(grow),
          from,
          sweep,
          false,
          _stroke(_accent(strength), width),
        );
      }
      canvas.restore();
    }

    rings(pi, pi, 0.5);
    canvas
      ..drawCircle(centre, radius, _fill(palette.main))
      ..drawCircle(centre, radius, _fade(ball, _art(1), _art(0.12)));
    rings(0, pi, 0.95);
  }

  /// Three rows of towers with lit windows.
  void _city(Canvas canvas, Size size, Random random) {
    final sky = Offset.zero & size;
    canvas.drawRect(sky, _fade(sky, _art(0), _art(0.55)));
    final moon = Offset(size.width * 0.78, size.height * 0.3);
    final radius = min(size.width, size.height) * 0.13;
    _glow(canvas, moon, radius * 2.4, _art(0.6));
    canvas.drawCircle(moon, radius, _fill(_art(0.95)));
    for (final (row, tallest) in [(0, 0.5), (1, 0.38), (2, 0.24)]) {
      var x = -20.0;
      while (x < size.width) {
        final width = 34 + random.nextDouble() * 58;
        final height =
            size.height * tallest * (0.45 + random.nextDouble() * 0.55);
        final tower = Rect.fromLTWH(x, size.height - height, width, height);
        canvas
          ..drawRect(tower, _fill(palette.main))
          ..drawRect(tower, _fill(_art(0.3 - row * 0.12)));
        if (random.nextInt(4) == 0) {
          canvas.drawLine(
            tower.topCenter,
            tower.topCenter.translate(0, -height * 0.18),
            _stroke(_art(0.6), 1.5),
          );
        }
        for (var wy = tower.top + 10; wy < size.height - 6; wy += 13) {
          for (var wx = tower.left + 7; wx < tower.right - 9; wx += 11) {
            if (random.nextInt(10) > 1 + row) continue;
            canvas.drawRect(
              Rect.fromLTWH(wx, wy, 4, 6),
              _fill(
                random.nextInt(3) == 0 ? _art(0.9) : _accent(0.45 + row * 0.25),
              ),
            );
          }
        }
        x += width + random.nextDouble() * 8;
      }
    }
  }

  /// Curtains of light over a line of hills.
  void _aurora(Canvas canvas, Size size, Random random) {
    _dots(canvas, size, random, 9000);
    for (var band = 0; band < 3; band++) {
      final colour = band == 1 ? _accent : _art;
      final base = size.height * (0.3 + band * 0.15);
      final tall = size.height * (0.34 - band * 0.05);
      for (var x = 0.0; x < size.width; x += 5) {
        final t = x / max(size.width, 600) * 2 * pi;
        final y =
            base +
            sin(t * 1.1 + band * 2) * size.height * 0.1 +
            sin(t * 2.7 + band) * size.height * 0.035;
        final light = 0.45 + 0.4 * sin(t * 9 + band * 3) * sin(t * 2.3);
        final ray = Rect.fromLTRB(x, y - tall, x + 5, y);
        canvas.drawRect(
          ray,
          _fade(ray, colour(0), colour(light.clamp(0.05, 0.85))),
        );
        final foot = Rect.fromLTRB(x, y, x + 5, y + 26);
        canvas.drawRect(
          foot,
          _fade(foot, colour(light.clamp(0.05, 0.85)), colour(0)),
        );
      }
    }
    _ridge(canvas, size, 0.84, 0.05, 0.22, 3);
  }

  /// Hills whose top is about [top] of the way down.
  void _ridge(
    Canvas canvas,
    Size size,
    double top,
    double rough,
    double strength,
    double seed,
  ) {
    final hills = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width + 8; x += 8) {
      final t = x / 260;
      hills.lineTo(
        x,
        size.height *
            (top -
                rough * (sin(t + seed) + 0.5 * sin(t * 2.3 + seed * 2)) * 0.7),
      );
    }
    hills
      ..lineTo(size.width + 8, size.height)
      ..close();
    canvas
      ..drawPath(hills, _fill(palette.main))
      ..drawPath(hills, _fill(_art(strength)));
  }

  /// Sparks that rise from a glow at the bottom.
  void _embers(Canvas canvas, Size size, Random random) {
    final low = Rect.fromLTRB(0, size.height * 0.45, size.width, size.height);
    canvas.drawRect(low, _fade(low, _art(0), _art(0.75)));
    for (var n = 0; n < 5; n++) {
      _glow(
        canvas,
        Offset(size.width * (n + 0.5) / 5, size.height * 1.05),
        size.height * (0.22 + random.nextDouble() * 0.2),
        _accent(0.45),
      );
    }
    final count = min(size.width * size.height / 5200, 500).round();
    for (var n = 0; n < count; n++) {
      final up = pow(random.nextDouble(), 1.7).toDouble();
      final at = Offset(
        random.nextDouble() * size.width,
        size.height * (1 - up),
      );
      final strength = (1 - up * 0.75) * (0.5 + random.nextDouble() * 0.5);
      final long = 3 + random.nextDouble() * 12;
      canvas.drawLine(
        at,
        at.translate((random.nextDouble() - 0.5) * 6, -long),
        _stroke(
          n % 3 == 0 ? _accent(strength) : _art(strength),
          1.2 + random.nextDouble() * 2.4,
        )..strokeCap = StrokeCap.round,
      );
    }
  }

  /// Rays from the surface, bubbles, and waves below each other.
  void _waves(Canvas canvas, Size size, Random random) {
    final light = Offset.zero & size;
    canvas.drawRect(light, _fade(light, _art(0.35), _art(0)));
    for (var n = 0; n < 6; n++) {
      final x = size.width * (0.05 + n * 0.19);
      final wide = size.width * (0.03 + (n % 3) * 0.02);
      final ray = Path()
        ..moveTo(x, 0)
        ..lineTo(x + wide, 0)
        ..lineTo(x + wide * 3 - size.width * 0.1, size.height * 0.75)
        ..lineTo(x - size.width * 0.1, size.height * 0.75)
        ..close();
      canvas.drawPath(
        ray,
        _fade(
          Rect.fromLTRB(0, 0, size.width, size.height * 0.75),
          _accent(0.28),
          _accent(0),
        ),
      );
    }
    for (var n = 0; n < 9; n++) {
      final x = random.nextDouble() * size.width;
      for (var up = 0; up < 7; up++) {
        final y = size.height * (0.95 - up * 0.07 - random.nextDouble() * 0.05);
        final at = Offset(x + (random.nextDouble() - 0.5) * 34, y);
        final radius = 2 + random.nextDouble() * 7;
        canvas
          ..drawCircle(at, radius, _stroke(_accent(0.75), 1.3))
          ..drawCircle(at, radius, _fill(_accent(0.12)));
      }
    }
    for (var row = 0; row < 5; row++) {
      final top = size.height * (0.58 + row * 0.09);
      final wave = Path()..moveTo(0, size.height);
      final edge = Path();
      for (var x = 0.0; x <= size.width + 6; x += 6) {
        final t = x / (150 + row * 35);
        final y = top + sin(t + row * 1.7) * 13 + sin(t * 2.1 + row) * 6;
        wave.lineTo(x, y);
        x == 0 ? edge.moveTo(x, y) : edge.lineTo(x, y);
      }
      wave
        ..lineTo(size.width + 6, size.height)
        ..close();
      canvas
        ..drawPath(wave, _fill(_art(0.16)))
        ..drawPath(edge, _stroke(_accent(0.3 + row * 0.1), 1.4));
    }
  }

  /// A branch in the corner, and petals in the wind.
  void _petals(Canvas canvas, Size size, Random random) {
    _glow(
      canvas,
      Offset(size.width, 0),
      max(size.width, size.height) * 0.7,
      _art(0.4),
    );
    void petal(Offset at, double long, double turn, Color colour) {
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(turn);
      canvas
        ..drawPath(
          Path()
            ..moveTo(0, 0)
            ..cubicTo(long * 0.6, -long * 0.3, long * 0.5, -long, 0, -long)
            ..cubicTo(-long * 0.5, -long, -long * 0.6, -long * 0.3, 0, 0),
          _fill(colour),
        )
        ..restore();
    }

    void flower(Offset at, double long) {
      final turn = random.nextDouble() * pi;
      for (var n = 0; n < 5; n++) {
        petal(at, long, turn + n * 2 * pi / 5, _art(0.8));
      }
      canvas.drawCircle(at, long * 0.2, _fill(_accent(1)));
    }

    final reach = min(size.width, size.height * 1.2);
    void branch(Offset from, double angle, double long, double thick) {
      final to = from + Offset(cos(angle), sin(angle)) * long;
      canvas.drawLine(
        from,
        to,
        _stroke(_art(0.45), thick)..strokeCap = StrokeCap.round,
      );
      if (long < reach * 0.05) {
        flower(to, 7 + random.nextDouble() * 6);
        return;
      }
      branch(
        to,
        angle + (random.nextDouble() - 0.4) * 0.5,
        long * 0.76,
        thick * 0.72,
      );
      branch(
        to,
        angle + (random.nextBool() ? 0.65 : -0.6),
        long * 0.58,
        thick * 0.6,
      );
    }

    branch(
      Offset(size.width + 8, size.height * 0.08),
      pi * 0.9,
      reach * 0.17,
      9,
    );
    final count = min(size.width * size.height / 16000, 160).round();
    for (var n = 0; n < count; n++) {
      petal(
        Offset(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height,
        ),
        5 + random.nextDouble() * 8,
        random.nextDouble() * 2 * pi,
        _art(0.25 + random.nextDouble() * 0.6),
      );
    }
  }

  /// The lines of equal height on a map.
  void _contours(Canvas canvas, Size size) {
    double height(double x, double y) =>
        sin(x / 210 + 1) * cos(y / 170) +
        0.6 * sin(x / 97 + y / 140) +
        0.35 * cos(y / 63 - x / 180);
    const step = 12.0;
    const levels = 11;
    final thin = Path(), thick = Path();
    for (var y = 0.0; y < size.height; y += step) {
      for (var x = 0.0; x < size.width; x += step) {
        final corners = [
          (Offset(x, y), height(x, y)),
          (Offset(x + step, y), height(x + step, y)),
          (Offset(x + step, y + step), height(x + step, y + step)),
          (Offset(x, y + step), height(x, y + step)),
        ];
        for (var n = 0; n < levels; n++) {
          final level = -1.7 + n * 0.34;
          final cuts = <Offset>[];
          for (var side = 0; side < 4; side++) {
            final (a, ha) = corners[side];
            final (b, hb) = corners[(side + 1) % 4];
            if ((ha < level) != (hb < level)) {
              cuts.add(Offset.lerp(a, b, (level - ha) / (hb - ha))!);
            }
          }
          for (var cut = 0; cut + 1 < cuts.length; cut += 2) {
            (n % 4 == 0 ? thick : thin)
              ..moveTo(cuts[cut].dx, cuts[cut].dy)
              ..lineTo(cuts[cut + 1].dx, cuts[cut + 1].dy);
          }
        }
      }
    }
    canvas
      ..drawPath(thin, _stroke(_art(0.55), 1))
      ..drawPath(thick, _stroke(_accent(0.6), 1.6));
  }

  /// Rows of mountains, the nearest one darkest.
  void _peaks(Canvas canvas, Size size, Random random) {
    final sun = Offset(size.width * 0.72, size.height * 0.34);
    final radius = min(size.width, size.height) * 0.12;
    _glow(canvas, sun, radius * 3, _accent(0.45));
    canvas.drawCircle(sun, radius, _fill(_accent(0.6)));
    for (var row = 0; row < 4; row++) {
      final low = size.height * (0.66 + row * 0.1);
      final tall = size.height * (0.24 - row * 0.035);
      final range = Path()..moveTo(-60, size.height);
      var x = -60.0;
      var isPeak = false;
      while (x < size.width + 160) {
        range.lineTo(
          x,
          low - (isPeak ? tall * (0.55 + random.nextDouble() * 0.45) : 0),
        );
        x += 50 + random.nextDouble() * 90;
        isPeak = !isPeak;
      }
      range
        ..lineTo(x, size.height)
        ..close();
      canvas
        ..drawPath(range, _fill(palette.main))
        ..drawPath(range, _fill(_art(0.22 + row * 0.2)));
    }
  }
}
