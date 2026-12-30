import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'still.dart';

/// A part of the engine that breaks. Its glass then goes dark, and only the hatch to its
/// repair can be pressed.
class Breakable extends StatefulWidget {
  const Breakable(
    this.module, {
    super.key,
    this.hasTape = true,
    required this.child,
  });

  final GrimModule module;

  /// Whether the tape of old repairs is on this, and not on something around it.
  final bool hasTape;
  final Widget child;

  @override
  State<Breakable> createState() => _BreakableState();
}

class _BreakableState extends State<Breakable> {
  GrimState? _state;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state?.shown.remove(this);
    _state = GrimScope.of(context).state..shown[this] = widget.module;
  }

  @override
  void dispose() {
    _state?.shown.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) {
      final Breakable(:module, :hasTape, :child) = widget;
      final isBroken = state.broken.contains(module);
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: isBroken,
            child: ExcludeSemantics(
              excluding: isBroken,
              child: IgnorePointer(ignoring: isBroken, child: child),
            ),
          ),
          if (hasTape) RepairTape(module),
          if (isBroken) _Wreck(module),
        ],
      );
    },
  );
}

/// What holds [module] together after it was mended.
class RepairTape extends StatelessWidget {
  const RepairTape(this.module, {super.key});

  final GrimModule module;

  static const _most = 2;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) => IgnorePointer(
      child: Still(
        child: CustomPaint(
          painter: _TapePainter(
            min(_most, state.patchesOn(module)),
            // The last gauge shows the real ping.
            isLeft: module == GrimModule.gauges,
          ),
        ),
      ),
    ),
  );
}

class _TapePainter extends CustomPainter {
  const _TapePainter(this.count, {required this.isLeft});

  final int count;
  final bool isLeft;

  @override
  void paint(Canvas canvas, Size size) {
    const tape = Rect.fromLTWH(-46, -10, 92, 20);
    for (var n = 0; n < count; n++) {
      canvas
        ..save()
        ..translate(isLeft ? 50.0 : size.width - 50 - n * 16, 14)
        ..rotate((-14 + n * 24) * pi / 180)
        ..drawRect(
          tape.translate(1, 3),
          Paint()
            ..color = const Color(0xAA000000)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
        )
        ..drawRect(tape, Paint()..color = const Color(0xFF6A675F));
      final thread = Paint()..color = const Color(0xFF77746C);
      for (var x = tape.left; x < tape.right; x += 6) {
        canvas.drawRect(Rect.fromLTWH(x, tape.top, 3, tape.height), thread);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_TapePainter old) => old.count != count;
}

class _Wreck extends StatelessWidget {
  const _Wreck(this.module);

  final GrimModule module;

  @override
  Widget build(BuildContext context) {
    final GrimScope(:clock, :onRepair) = GrimScope.of(context);
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const Still(child: CustomPaint(painter: _GlassPainter())),
          if (!MediaQuery.disableAnimationsOf(context))
            RepaintBoundary(child: CustomPaint(painter: _SmokePainter(clock))),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Transform.rotate(
                  angle: -2.5 * pi / 180,
                  child: GrimTap(
                    onTap: () => onRepair(module),
                    child: Container(
                      decoration: BoxDecoration(
                        color: GrimColours.amber,
                        border: Border.all(color: GrimColours.black, width: 3),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 7),
                      child: Column(
                        children: [
                          Text(
                            module.trouble,
                            style: GrimFonts.titleStyle(
                              25,
                              color: GrimColours.black,
                            ),
                          ),
                          Text(
                            'Open the hatch and fix it',
                            style: GrimFonts.textStyle(
                              16,
                              color: GrimColours.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Dark glass with cracks.
class _GlassPainter extends CustomPainter {
  const _GlassPainter();

  /// In a box of 400 by 200.
  static const _cracks = [
    [
      (0, 34), (60, 60), (92, 40), (150, 88), (210, 70), (262, 118), //
      (330, 96), (400, 140),
    ],
    [(150, 88), (132, 140), (160, 200)],
    [(262, 118), (250, 160), (276, 200)],
    [(92, 40), (110, 0)],
    [(330, 96), (352, 40), (340, 0)],
    [(60, 60), (40, 110), (0, 130)],
    [(150, 88), (176, 120), (262, 118)],
    [(210, 70), (230, 30), (300, 24)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xCC060302),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFFB7A47A);
    for (final crack in _cracks) {
      canvas.drawPath(
        Path()..addPolygon([
          for (final (x, y) in crack)
            Offset(x / 400 * size.width, y / 200 * size.height),
        ], false),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_GlassPainter old) => false;
}

class _SmokePainter extends CustomPainter {
  _SmokePainter(this.clock) : super(repaint: clock);

  final EngineClock clock;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (n, across) in const [0.2, 0.7, 0.45].indexed) {
      final age = (clock.value / 4 + n * 0.37) % 1;
      final radius = 24 + age * 34;
      final centre = Offset(
        size.width * across + sin(age * 5 + n) * 10,
        size.height * (1.1 - age * 1.2),
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Color.fromRGBO(150, 140, 125, 0.5 * sin(age * pi)),
              const Color(0x00968C7D),
            ],
          ).createShader(Rect.fromCircle(center: centre, radius: radius)),
      );
    }
    for (final (n, place) in const [(0.12, 0.25), (0.9, 0.75)].indexed) {
      final age = (clock.value / 2.6 + n * 0.5) % 1;
      if (age > 0.12) continue;
      final centre = Offset(size.width * place.$1, size.height * place.$2);
      final spark = Paint()
        ..strokeWidth = 3
        ..color = n == 0 ? const Color(0xFFFFC04D) : const Color(0xFFFF8A2A);
      for (final way in const [
        Offset(-22, -18), Offset(22, -24), Offset(26, 4), //
        Offset(10, 26), Offset(-20, 16),
      ]) {
        canvas.drawLine(centre, centre + way, spark);
      }
    }
  }

  @override
  bool shouldRepaint(_SmokePainter old) => old.clock != clock;
}
