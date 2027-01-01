import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../scene_fonts.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';

/// Skulls and candles. A click snuffs a candle or lights it.
class CandleShelf extends StatelessWidget {
  const CandleShelf({super.key});

  static const _step = 34.2;

  static bool _isSkull(int n) => n % 3 == 1;
  static double heightOf(int candle) => 9.0 + (candle * 7) % 11;

  @override
  Widget build(BuildContext context) {
    final clock = GrimScope.of(context).clock;
    return LayoutBuilder(
      builder: (context, box) => ToyBuilder(
        builder: (context, state) => Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(painter: _ShelfPainter(clock, state)),
              ),
            ),
            for (var n = 0; 6 + (n + 1) * _step < box.maxWidth; n++)
              if (!_isSkull(n))
                Positioned(
                  left: 6 + n * _step,
                  top: 0,
                  width: 34,
                  height: 42,
                  child: GrimTap(
                    label: 'Candle ${n + 1}',
                    isOn: state.isLit(n),
                    onTap: () => state.snuffOrLight(n),
                    child: const SizedBox.expand(),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _ShelfPainter extends CustomPainter {
  _ShelfPainter(this.clock, this.state)
    : _snuffed = state.snuffed,
      super(repaint: clock);

  final EngineClock clock;
  final GrimState state;
  final int _snuffed;

  static const _skulls = [
    Color(0xFFCBBB92),
    Color(0xFF9D8C66),
    Color(0xFFB8A67C),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(
        Rect.fromLTWH(0, 40, size.width, 3),
        Paint()..color = GrimColours.rust,
      )
      ..drawRect(
        Rect.fromLTWH(0, 43, size.width, size.height - 43),
        Paint()..color = GrimColours.ink,
      );
    for (var n = 0; 6 + (n + 1) * CandleShelf._step < size.width; n++) {
      final x = 6 + n * CandleShelf._step;
      if (CandleShelf._isSkull(n)) {
        skull.paintIn(
          canvas,
          Rect.fromLTWH(x, 8.0 + n % 2 * 2, 29, 32),
          _skulls[n % 4 % 3],
        );
        continue;
      }
      final height = CandleShelf.heightOf(n);
      final wax = Rect.fromLTWH(x + 10, 40 - height, 14, height);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          wax,
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        Paint()
          ..shader = const LinearGradient(
            colors: [GrimColours.bone, Color(0xFFA08C62)],
          ).createShader(wax),
      );
      if (!state.isLit(n)) continue;
      final flicker =
          sin(clock.value * 3.1 + n * 1.7) * 0.6 +
          sin(clock.value * 7.3 + n) * 0.4;
      final high = 17 * (1 + flicker * 0.09);
      final wide = 12 * (1 - flicker * 0.06);
      final foot = Offset(x + 17, wax.top);
      canvas.drawCircle(
        foot.translate(0, -9),
        17,
        Paint()
          ..shader =
              const RadialGradient(
                colors: [Color(0x80FF821E), Color(0x00FF821E)],
              ).createShader(
                Rect.fromCircle(center: foot.translate(0, -9), radius: 17),
              ),
      );
      final flame = Path()
        ..moveTo(foot.dx, foot.dy)
        ..quadraticBezierTo(
          foot.dx - wide,
          foot.dy - high * 0.35,
          foot.dx + flicker,
          foot.dy - high,
        )
        ..quadraticBezierTo(
          foot.dx + wide,
          foot.dy - high * 0.35,
          foot.dx,
          foot.dy,
        );
      canvas.drawPath(
        flame,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0, 0.5),
            radius: 0.8,
            colors: [Color(0xFFFFF3C4), Color(0xFFFFAE35), Color(0xFFD8480F)],
            stops: [0.2, 0.6, 1],
          ).createShader(flame.getBounds()),
      );
    }
  }

  @override
  bool shouldRepaint(_ShelfPainter old) =>
      old.clock != clock || old.state != state || old._snuffed != _snuffed;
}

/// Wisdom that runs along the bottom.
class WisdomTape extends StatelessWidget {
  const WisdomTape({super.key});

  static const _text =
      'The ninth server stands \u2020 Oil the hinges \u2020 There is only the '
      'backlog \u2020 Lost packets are remembered by name \u2020 Report all hope '
      'to your nearest duck \u2020 The sandwich endures \u2020 Praise the '
      'uplink, fear the firewall \u2020 Nobody has read the manual and lived '
      '\u2020 Tuesday comes for us all \u2020 Do not feed the engine after '
      'midnight \u2020 ';

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _TapePainter(GrimScope.of(context).clock)),
  );
}

class _TapePainter extends CustomPainter {
  _TapePainter(this.clock) : super(repaint: clock);

  final EngineClock clock;

  /// Laid out once, and again when the typeface is there.
  static ((bool, String), TextPainter)? _laidOut;

  static TextPainter get _words {
    const font = SceneFont.grenzeGotisch;
    final from = (font.isHere, font.family);
    if (_laidOut case (final before, final words) when before == from) {
      return words;
    }
    final words = TextPainter(
      text: TextSpan(
        text: WisdomTape._text,
        style: GrimFonts.titleStyle(18, color: const Color(0xFFF3CF78)),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _laidOut = (from, words);
    return words;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final words = _words;
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = GrimColours.oxblood)
      ..drawRect(
        Rect.fromLTWH(0, 0, size.width, 2),
        Paint()..color = GrimColours.brass,
      );
    final width = words.width;
    for (var x = -(clock.value * 24 % width); x < size.width; x += width) {
      words.paint(canvas, Offset(x, (size.height - words.height) / 2 + 1));
    }
  }

  @override
  bool shouldRepaint(_TapePainter old) => old.clock != clock;
}

/// A lantern on a chain.
class SwingingLantern extends StatelessWidget {
  const SwingingLantern({super.key});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _LanternPainter(GrimScope.of(context).clock));
}

class _LanternPainter extends CustomPainter {
  _LanternPainter(this.clock) : super(repaint: clock);

  final EngineClock clock;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 2, 0)
      ..rotate(sin(clock.value * 1.25) * 0.2)
      ..translate(-size.width / 2, 0);
    lantern.paintIn(canvas, Offset.zero & size, GrimColours.brass);
  }

  @override
  bool shouldRepaint(_LanternPainter old) => old.clock != clock;
}

/// A strip of paper under a blob of wax.
class Oath extends StatelessWidget {
  const Oath(this.text, {super.key, required this.degrees});

  final String text;
  final double degrees;

  static const size = Size(46, 100);

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Transform.rotate(
      angle: degrees * pi / 180,
      child: CustomPaint(
        painter: const _OathPainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 26, 3, 4),
          child: Text(
            text,
            textScaler: TextScaler.noScaling,
            textAlign: TextAlign.center,
            overflow: TextOverflow.clip,
            style: GrimFonts.titleStyle(13, color: const Color(0xFF3A0D0C)),
          ),
        ),
      ),
    ),
  );
}

class _OathPainter extends CustomPainter {
  const _OathPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paper = Rect.fromLTWH(0, 9, size.width, size.height - 9);
    final wax = Offset(size.width / 2, 12);
    canvas
      ..drawRect(
        paper.shift(const Offset(1, 3)),
        Paint()..color = const Color(0x99000000),
      )
      ..drawRect(paper, Paint()..color = const Color(0xFF96855D))
      ..drawCircle(wax, 14, Paint()..color = const Color(0xFF7C100E))
      ..drawCircle(wax, 10, Paint()..color = const Color(0xFFB4261E));
  }

  @override
  bool shouldRepaint(_OathPainter old) => false;
}

/// What the night shift left on the switches.
class NightNote extends StatelessWidget {
  const NightNote({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Transform.rotate(
      angle: -3 * pi / 180,
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 3, 7, 5),
        decoration: const BoxDecoration(
          color: Color(0xFF96855D),
          boxShadow: [
            BoxShadow(color: GrimColours.black, offset: Offset(1, 3)),
          ],
        ),
        child: Text(
          'Do NOT wake the crows again',
          textScaler: TextScaler.noScaling,
          maxLines: 2,
          style: GrimFonts.titleStyle(
            15,
            height: 0.95,
            color: const Color(0xFF5C0C0A),
          ),
        ),
      ),
    ),
  );
}

/// Everything in the air above the machine: crows, fog, embers, eyes, the red moon and the
/// dark that comes with snuffed candles. It never takes a click.
class Weather extends StatelessWidget {
  const Weather({super.key});

  @override
  Widget build(BuildContext context) {
    final clock = GrimScope.of(context).clock;
    return IgnorePointer(
      child: RepaintBoundary(
        child: ToyBuilder(
          builder: (context, state) => CustomPaint(
            size: Size.infinite,
            painter: WeatherPainter(
              clock,
              darkness: state.darkness,
              has: {
                for (final name in WeatherPainter.kinds)
                  if (state.isOn(name)) name,
              },
              isStill: MediaQuery.disableAnimationsOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class WeatherPainter extends CustomPainter {
  WeatherPainter(
    this.clock, {
    required this.darkness,
    required this.has,
    required this.isStill,
  }) : super(repaint: clock);

  static const kinds = ['Crows', 'Fog', 'Red moon', 'Eyes', 'Embers'];

  final EngineClock clock;
  final double darkness;
  final Set<String> has;

  /// Embers that hang in the air look like dirt on the screen, so they go.
  final bool isStill;

  @override
  void paint(Canvas canvas, Size size) {
    final time = clock.value;
    final rect = Offset.zero & size;
    if (has.contains('Eyes')) _eyes(canvas, size, time);
    if (has.contains('Fog')) _fog(canvas, size, time);
    if (has.contains('Red moon')) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0.56, -0.76),
            radius: 1,
            colors: [Color(0x4DFF3C1E), Color(0x33960000)],
          ).createShader(rect),
      );
    }
    if (darkness > 0) {
      canvas.drawRect(rect, Paint()..color = Color.fromRGBO(0, 0, 0, darkness));
    }
    if (has.contains('Embers') && !isStill) _embers(canvas, size, time);
    if (has.contains('Crows')) _crows(canvas, size, time);
  }

  /// From 0 to 1 and back, softly.
  static double _swing(double turns) => 0.5 - cos(turns * pi) / 2;

  void _eyes(Canvas canvas, Size size, double time) {
    for (var n = 0; n < 14; n++) {
      final at = Offset(
        30 + (n * 397) % max(1, size.width - 120),
        size.height * 0.17 + (n * 211) % max(1, size.height * 0.75),
      );
      // Each pair blinks once in six seconds.
      final phase = (time + n * 0.9) % 6;
      final open = phase < 0.3 ? (phase - 0.15).abs() / 0.15 : 1.0;
      eyes.paintIn(
        canvas,
        Rect.fromCenter(center: at, width: 64, height: 26 * max(0.08, open)),
        GrimColours.gold,
      );
    }
  }

  void _fog(Canvas canvas, Size size, double time) {
    final drift = (_swing(time / 24) - 0.5) * 320;
    for (final (x, y, colour) in const [
      (0.25, 0.95, Color(0x6BAABEAA)),
      (0.7, 1.0, Color(0x7596AFA0)),
    ]) {
      final cloud = Rect.fromCenter(
        center: Offset(size.width * x + drift, size.height * y),
        width: size.width * 1.1,
        height: size.height * 0.75,
      );
      canvas.drawOval(
        cloud,
        Paint()
          ..shader = RadialGradient(
            colors: [colour, colour.withValues(alpha: 0)],
            transform: FlatGradient(cloud),
          ).createShader(cloud),
      );
    }
  }

  void _embers(Canvas canvas, Size size, double time) {
    final paint = Paint();
    for (var n = 0; n < 22; n++) {
      final life = (time / 9 + n * 17 % 90 / 90) % 1;
      final fade = life < 0.15 ? life / 0.15 : 1 - (life - 0.15) / 0.85;
      canvas.drawCircle(
        Offset(
          (n * 271) % size.width + 60 * life,
          size.height * (0.72 + n * 97 % 240 / 900) - size.height * 0.7 * life,
        ),
        1.5 + n % 3 / 2,
        paint..color = Color.fromRGBO(255, 138, 42, fade.clamp(0, 1)),
      );
    }
  }

  void _crows(Canvas canvas, Size size, double time) {
    const ways = [
      Offset.zero,
      Offset(240, -60),
      Offset(420, 150),
      Offset(720, -30),
    ];
    for (var n = 0; n < 9; n++) {
      final along = _swing(time / 11 + n * 0.21) * 2.999;
      final way = Offset.lerp(
        ways[along.floor()],
        ways[along.floor() + 1],
        along % 1,
      )!;
      final flap = isStill ? 1.0 : 0.82 + 0.18 * sin(time * 9 + n);
      crow.paintIn(
        canvas,
        Rect.fromLTWH(
          (20 + n * size.width / 17 + way.dx) % size.width,
          size.height * 0.15 + (n * 173) % (size.height * 0.6) + way.dy,
          112,
          66 * flap,
        ),
        GrimColours.black,
      );
    }
  }

  @override
  bool shouldRepaint(WeatherPainter old) =>
      old.clock != clock ||
      old.darkness != darkness ||
      old.isStill != isStill ||
      old.has.length != has.length ||
      !old.has.containsAll(has);
}
