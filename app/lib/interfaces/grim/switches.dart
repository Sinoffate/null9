import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'breakable.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'overflowing.dart';
import 'parts.dart';
import 'still.dart';

/// Sixty switches of five kinds. A few of them change the look of the engine.
class SwitchBoard extends StatelessWidget {
  const SwitchBoard({super.key});

  /// What it takes for all of them, each large enough for a finger.
  static double heightFor(double width) {
    final across = max(3, (width - 28 + _gap) ~/ (_width + _gap));
    return (grimSwitches.length / across).ceil() * (50 + _gap) + 58;
  }

  static const _width = 60.0, _gap = 2.0, _least = 40.0, _most = 92.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // The buttons that just work can take all of the room.
      if (box.maxHeight < 110) return const SizedBox.shrink();
      return Breakable(
        GrimModule.switches,
        child: GrimPanel(
          colour: const Color(0xFF121113),
          label: 'Sixty holy switches',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 5,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 14),
                child: PlateTitle('Sixty holy switches'),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final across = max(
                      3,
                      (box.maxWidth + _gap) ~/ (_width + _gap),
                    );
                    final down = (grimSwitches.length / across).ceil();
                    // Whole rows, also when they don't all fit.
                    final room = box.maxHeight + _gap;
                    final fits = down * (_least + _gap) <= room;
                    final under = fits ? room : room - Overflowing.lineHeight;
                    final rows = fits ? down : max(1, under ~/ (_least + _gap));
                    return Overflowing(
                      count: grimSwitches.length,
                      across: across,
                      gap: _gap,
                      builder: (controller) => GridView.builder(
                        controller: controller,
                        padding: EdgeInsets.zero,
                        itemCount: grimSwitches.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: across,
                          mainAxisSpacing: _gap,
                          crossAxisSpacing: _gap,
                          mainAxisExtent: (under / rows - _gap).clamp(
                            20,
                            _most,
                          ),
                        ),
                        itemBuilder: (context, n) => _Switch(n),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

enum SwitchKind { toggle, dial, rocker, slider, knife }

/// Mixes the kinds, so that no two beside each other are the same.
SwitchKind kindOf(int n) => SwitchKind.values[(n * 7 + n ~/ 6 * 2) % 5];

class _Switch extends StatelessWidget {
  const _Switch(this.n);

  final int n;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) {
      final one = grimSwitches[n];
      final isOn = state.isOn(one.name);
      return GrimTap(
        key: ValueKey(one.name),
        label: one.name,
        isOn: isOn,
        onTap: () => state.flick(one),
        child: Sprung(
          value: isOn ? 1 : 0,
          builder: (context, turned) => Still(
            child: CustomPaint(
              painter: SwitchPainter(kindOf(n), turned, isOn: isOn),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(3, 0, 3, 3),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      one.name,
                      style: GrimFonts.textStyle(
                        14,
                        height: 1,
                        color: isOn
                            ? const Color(0xFFFFE9B8)
                            : GrimColours.dust,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// [turned] is 0 for off and 1 for on, and goes a little beyond both on the way.
class SwitchPainter extends CustomPainter {
  const SwitchPainter(this.kind, this.turned, {required this.isOn});

  final SwitchKind kind;
  final double turned;
  final bool isOn;

  /// The drawing is made for the smallest cell.
  static double scaleFor(Size cell) =>
      min(cell.height / 42, cell.width / 56).clamp(0.9, 1.7);

  static const _metal = LinearGradient(
    colors: [Color(0xFFF1E6C6), Color(0xFF8A7A5E), Color(0xFF3A3024)],
  );

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final scale = scaleFor(size);
    final paint = Paint();
    canvas
      ..drawRect(
        rect,
        paint..color = isOn ? const Color(0xFF2E1310) : const Color(0xFF1B1817),
      )
      ..drawRect(
        rect.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0xFF3A2C1A),
      );
    final lamp = Offset(size.width - 7, 7);
    if (isOn) {
      canvas.drawCircle(lamp, 6, Paint()..color = const Color(0x66FF5A26));
    }
    canvas
      ..drawCircle(
        lamp,
        3,
        Paint()..color = isOn ? GrimColours.ember : const Color(0xFF2A1410),
      )
      ..save()
      ..translate(size.width / 2, (size.height - 16 * scale) / 2)
      ..scale(scale)
      ..translate(-26, -12);
    switch (kind) {
      case SwitchKind.toggle:
        _toggle(canvas);
      case SwitchKind.dial:
        _dial(canvas);
      case SwitchKind.rocker:
        _rocker(canvas);
      case SwitchKind.slider:
        _slider(canvas);
      case SwitchKind.knife:
        _knife(canvas);
    }
    canvas.restore();
  }

  static Paint _fill(Color colour) => Paint()..color = colour;
  static Paint _shine(Rect rect) => Paint()..shader = _metal.createShader(rect);

  void _toggle(Canvas canvas) {
    const centre = Offset(26, 12);
    canvas
      ..drawCircle(centre, 10, _fill(const Color(0xFF2B2620)))
      ..drawCircle(centre, 7, _fill(const Color(0xFF6B6150)))
      ..drawCircle(centre, 4, _fill(GrimColours.black))
      ..save()
      ..translate(26, 12)
      // Seen from the front, the lever gets short on its way over.
      ..scale(1, turned * 2 - 1);
    const lever = Rect.fromLTWH(-4, -13, 8, 13);
    canvas
      ..drawRRect(
        RRect.fromRectAndCorners(
          lever,
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        ),
        _shine(lever),
      )
      ..restore();
  }

  void _dial(Canvas canvas) {
    final mark = Paint()
      ..color = const Color(0xFFB09C70)
      ..strokeWidth = 2;
    canvas
      ..save()
      ..translate(26, 12);
    for (var n = -2; n <= 2; n++) {
      final way = Offset.fromDirection(n * 0.54 - pi / 2);
      canvas.drawLine(way * 10, way * 13, mark);
    }
    canvas
      ..drawCircle(Offset.zero, 10, _fill(GrimColours.black))
      ..drawCircle(Offset.zero, 9, _fill(const Color(0xFF3F3427)))
      ..rotate((turned * 124 - 62) * pi / 180)
      ..drawRect(
        const Rect.fromLTWH(-1.5, -9, 3, 9),
        _fill(const Color(0xFFFF7A2A)),
      )
      ..restore();
  }

  void _rocker(Canvas canvas) {
    canvas
      ..drawRRect(
        RRect.fromLTRBR(7, 2, 45, 22, const Radius.circular(3)),
        _fill(GrimColours.black),
      )
      ..save()
      ..translate(26, 12);
    // The side that is pressed goes away from the eye, so it gets narrower.
    final left = 16 - 5 * (1 - turned), right = 16 - 5 * turned;
    canvas
      ..drawRect(
        Rect.fromLTRB(-left, -8, 0, 8),
        _fill(
          Color.lerp(
            const Color(0xFF3A100B),
            const Color(0xFF8A2A1E),
            turned.clamp(0, 1),
          )!,
        ),
      )
      ..drawRect(
        Rect.fromLTRB(0, -8, right, 8),
        _fill(
          Color.lerp(
            const Color(0xFF7A2519),
            const Color(0xFF2A0B07),
            turned.clamp(0, 1),
          )!,
        ),
      )
      ..drawRect(Rect.fromLTWH(-left + 6, -4, 2, 8), _fill(GrimColours.bone))
      ..drawCircle(
        Offset(right - 8, 0),
        3,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = const Color(0xFFB09C70),
      )
      ..restore();
  }

  void _slider(Canvas canvas) {
    final grip = Rect.fromLTWH(4 + 32 * turned, 2, 12, 20);
    canvas
      ..drawRect(const Rect.fromLTWH(3, 10, 46, 5), _fill(GrimColours.black))
      ..drawRect(
        const Rect.fromLTWH(3, 15, 46, 1),
        _fill(const Color(0xFF5A4C3A)),
      )
      ..drawRRect(
        RRect.fromRectAndRadius(grip, const Radius.circular(2)),
        _shine(grip),
      )
      ..drawRect(
        Rect.fromLTWH(grip.left + 5, 2, 2, 20),
        _fill(GrimColours.black),
      );
  }

  void _knife(Canvas canvas) {
    canvas
      ..drawRect(
        const Rect.fromLTWH(4, 15, 8, 8),
        _fill(const Color(0xFF8A5A2A)),
      )
      ..drawRect(
        const Rect.fromLTWH(38, 11, 3, 12),
        _fill(const Color(0xFF8A5A2A)),
      )
      ..drawRect(
        const Rect.fromLTWH(44, 11, 3, 12),
        _fill(const Color(0xFF8A5A2A)),
      )
      ..save()
      ..translate(10, 18.5)
      ..rotate((turned - 1) * 34 * pi / 180)
      ..drawRect(
        const Rect.fromLTWH(-3, -2.5, 38, 5),
        _fill(const Color(0xFFE0A45C)),
      )
      ..drawRect(
        const Rect.fromLTWH(-3, 1, 38, 1.5),
        _fill(const Color(0xFF7A4A1C)),
      )
      ..drawRRect(
        RRect.fromLTRBR(30, -5, 39, 5, const Radius.circular(3)),
        _fill(const Color(0xFF6B6150)),
      )
      ..drawRRect(
        RRect.fromLTRBR(31, -4, 38, 4, const Radius.circular(3)),
        _fill(const Color(0xFF1A1210)),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(SwitchPainter old) =>
      old.turned != turned || old.isOn != isOn || old.kind != kind;
}
