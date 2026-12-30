import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../stream_details/detail_parts.dart';
import 'drawings.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'still.dart';

/// Seven gauges. The last one shows the real ping of the call.
class Gauges extends StatelessWidget {
  const Gauges({super.key});

  static const height = 108.0, lowHeight = 94.0;

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host, :clock) = GrimScope.of(context);
    return GrimPanel(
      colour: GrimColours.iron,
      label: 'Gauges',
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          host.session,
          host.session.calls.connection,
        ]),
        builder: (context, _) => ToyBuilder(
          builder: (context, state) {
            final ping = host.session.calls.connection.value?.ping;
            final isDoomed = state.isOn('Doom');
            final wild = isDoomed ? 58.0 : 18.0;
            return Row(
              children: [
                for (final (name, value, rest, wobble)
                    in [
                      ('Dread', isDoomed ? 'Yes' : 'Ample', 40.0, wild),
                      (
                        'Wrath',
                        state.isOn('Wrath') ? 'Boiling' : 'Simmering',
                        5.0,
                        wild,
                      ),
                      ('Incense', 'Thick', 5.0, wild),
                      ('Hope', 'None', -84.0, 0.0),
                      (
                        'Sandwich',
                        state.isOn('Hunger') ? 'At risk' : 'Holy',
                        5.0,
                        wild,
                      ),
                      (
                        'Guilt',
                        state.snuffed > 5 ? 'Yours' : 'Shared',
                        5.0,
                        wild,
                      ),
                      (
                        'Ping',
                        ping != null
                            ? timeInWords(ping)
                            : host.session.callChannel == null
                            ? 'No call'
                            : 'Unknown',
                        // The red begins at 250 ms, as in the details of the call.
                        ping == null
                            ? -84.0
                            : min(84.0, ping.inMilliseconds / 250 * 112 - 84),
                        0.0,
                      ),
                    ].indexed.map(
                      (one) => (one.$2.$1, one.$2.$2, one.$2.$3, one.$2.$4),
                    ))
                  Expanded(
                    child: MergeSemantics(
                      child: Column(
                        children: [
                          Expanded(
                            child: RepaintBoundary(
                              child: Sprung(
                                value: rest,
                                duration: const Duration(milliseconds: 900),
                                curve: const Cubic(0.3, 2, 0.5, 1),
                                builder: (context, rest) => CustomPaint(
                                  size: Size.infinite,
                                  painter: _GaugePainter(
                                    clock,
                                    rest: rest,
                                    wobble: wobble,
                                    phase: name.length * 2.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Still(
                            child: FittedBox(
                              child: Text(
                                name,
                                style: GrimFonts.titleStyle(
                                  19,
                                  color: GrimColours.bone,
                                ),
                              ),
                            ),
                          ),
                          Still(
                            child: FittedBox(
                              child: Text(
                                value,
                                style: GrimFonts.textStyle(
                                  15,
                                  height: 1,
                                  color: const Color(0xFFF3CF78),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter(
    this.clock, {
    required this.rest,
    required this.wobble,
    required this.phase,
  }) : super(repaint: wobble == 0 ? null : clock);

  final EngineClock clock;

  /// In degrees from straight up, as is [wobble].
  final double rest;
  final double wobble;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = min(size.width / 76, size.height / 54);
    canvas
      ..translate((size.width - 76 * scale) / 2, 0)
      ..scale(scale)
      ..clipRect(const Rect.fromLTWH(0, 0, 76, 54));
    const centre = Offset(38, 38);
    for (final (radius, colour) in const [
      (37.0, GrimColours.black),
      (35.0, GrimColours.brass),
      (31.0, GrimColours.parchmentDark),
    ]) {
      canvas.drawCircle(centre, radius, Paint()..color = colour);
    }
    final band = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    const round = Rect.fromLTRB(13, 17, 63, 67);
    canvas
      ..drawArc(round, pi, 1.15, false, band..color = const Color(0xFF2F4A41))
      ..drawArc(
        round,
        2 * pi - 1.15,
        1.15,
        false,
        band..color = const Color(0xFFA01410),
      );
    final at = rest + sin(clock.value * 1.6 + phase) * wobble;
    canvas
      ..save()
      ..translate(38, 42)
      ..rotate(at.clamp(-88, 88) * pi / 180)
      ..drawPath(
        Path()
          ..moveTo(-3, 2)
          ..lineTo(0, -30)
          ..lineTo(3, 2)
          ..close(),
        Paint()..color = const Color(0xFF120B0C),
      )
      ..restore()
      ..drawCircle(
        const Offset(38, 42),
        5,
        Paint()..color = const Color(0xFF120B0C),
      );
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.rest != rest ||
      old.wobble != wobble ||
      old.phase != phase ||
      old.clock != clock;
}

/// Pipes that glow while someone in the call talks, and keys that make no sound.
class Organ extends StatelessWidget {
  const Organ({super.key});

  static const height = 136.0;

  @override
  Widget build(BuildContext context) {
    final GrimScope(:host, :clock) = GrimScope.of(context);
    final calls = host.session.calls;
    return GrimPanel(
      colour: const Color(0xFF17110F),
      label: 'Organ of the lost packets',
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 3,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 12),
            child: PlateTitle('Organ of the lost packets'),
          ),
          Expanded(
            child: RepaintBoundary(
              child: ToyBuilder(
                builder: (context, state) => ValueListenableBuilder(
                  valueListenable: calls.state,
                  builder: (context, call, _) => CustomPaint(
                    painter: _PipesPainter(
                      clock,
                      key: state.organKey,
                      isSinging: call.people.any(
                        (person) => person.isTalking && !person.isMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 34,
            child: ToyBuilder(
              builder: (context, state) => Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  for (final (n, key) in GrimState.organKeys.indexed)
                    Expanded(
                      child: _Key(
                        key,
                        isPressed: state.organKey == n,
                        onTap: () => state.playOrgan(n),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(this.name, {required this.isPressed, required this.onTap});

  final String name;
  final bool isPressed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = name.endsWith('#');
    return GrimTap(
      label: 'Organ key $name, silent',
      onTap: onTap,
      child: Still(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isPressed
                ? const Color(0xFFE0503A)
                : isDark
                ? const Color(0xFF0B0708)
                : const Color(0xFFD9CAA2),
            border: Border.all(color: Colors.black),
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(4),
            ),
          ),
          child: Align(
            alignment: const Alignment(0, 0.5),
            child: FittedBox(
              child: Text(
                name,
                style: GrimFonts.textStyle(
                  14,
                  height: 1,
                  color: isDark && !isPressed
                      ? const Color(0xFFD9CAA2)
                      : GrimColours.black,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PipesPainter extends CustomPainter {
  _PipesPainter(this.clock, {required this.key, required this.isSinging})
    : super(repaint: isSinging ? clock : null);

  final EngineClock clock;
  final int? key;
  final bool isSinging;

  @override
  void paint(Canvas canvas, Size size) {
    const pipes = 26, gap = 3.0;
    final wide = (size.width - gap * (pipes - 1)) / pipes;
    final beat = (clock.value * 3).floor();
    for (var n = 0; n < pipes; n++) {
      final isHot = n % 13 == key || isSinging && (n + beat) % 5 == 0;
      final high =
          size.height *
          min(1, 0.4 + (12.5 - n).abs() * 0.036 + (isHot ? 0.14 : 0));
      final pipe = Rect.fromLTWH(
        n * (wide + gap),
        size.height - high,
        wide,
        high,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          pipe,
          topLeft: const Radius.circular(6),
          topRight: const Radius.circular(6),
        ),
        Paint()
          ..shader = LinearGradient(
            colors: isHot
                ? const [Color(0xFFFF9D4D), Color(0xFFA01410)]
                : const [Color(0xFFC8B27A), Color(0xFF54411F)],
          ).createShader(pipe),
      );
    }
  }

  @override
  bool shouldRepaint(_PipesPainter old) =>
      old.key != key || old.isSinging != isSinging || old.clock != clock;
}

/// Takes three presses and a countdown to go to the normal view, which one press on "Normal
/// view" does too.
class DangerButton extends StatelessWidget {
  const DangerButton({super.key, required this.onUnmake});

  final VoidCallback onUnmake;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) {
      final off = state.coversOff;
      final word = const [
        'Lift the grate',
        'Break the chain',
        'Unmake the engine',
      ][off];
      final note = const [
        'Something is under here',
        'Something is still under here',
        'Takes you back to the normal view',
      ][off];
      return GrimTap(
        label: '$word. $note',
        onTap: off < 2 ? state.liftCover : onUnmake,
        child: Still(
          child: CustomPaint(
            painter: const _StripesPainter(),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Container(
                decoration: BoxDecoration(
                  color: const [
                    Color(0xFF2B2626),
                    Color(0xFF3D1013),
                    Color(0xFF8D1713),
                  ][off],
                  border: Border.all(color: GrimColours.black, width: 3),
                ),
                padding: const EdgeInsets.all(5),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final isTall = box.maxHeight > 90;
                    final picture = DrawnPicture(
                      skull,
                      width: isTall ? 44 : 24,
                      colour: const [
                        Color(0xFF6D6455),
                        Color(0xFFB09C70),
                        Color(0xFFFFF0C9),
                      ][off],
                    );
                    final words = Text(
                      word,
                      textAlign: TextAlign.center,
                      style: GrimFonts.titleStyle(
                        23,
                        color: const Color(0xFFFFF0C9),
                      ),
                    );
                    return Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: isTall
                            ? SizedBox(
                                width: 104,
                                child: Column(
                                  spacing: 4,
                                  children: [
                                    picture,
                                    words,
                                    Text(
                                      note,
                                      textAlign: TextAlign.center,
                                      style: GrimFonts.textStyle(
                                        15,
                                        color: const Color(0xFFFFF0C9),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Row(spacing: 8, children: [picture, words]),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _StripesPainter extends CustomPainter {
  const _StripesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas
      ..clipRect(rect)
      ..drawRect(rect, Paint()..color = const Color(0xFF120B0C));
    final stripe = Paint()
      ..color = const Color(0xFF7A5A1E)
      ..strokeWidth = 15;
    for (var x = -size.height; x < size.width + size.height; x += 42) {
      canvas.drawLine(
        Offset(x - 10, size.height + 10),
        Offset(x + size.height + 10, -10),
        stripe,
      );
    }
    canvas.drawRect(
      rect.deflate(1.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = GrimColours.black,
    );
  }

  @override
  bool shouldRepaint(_StripesPainter old) => false;
}
