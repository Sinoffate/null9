import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'dice.dart';

/// One die as it fell. Dice with six sides have dots, and others their number.
class DieFace extends StatelessWidget {
  const DieFace(this.sides, this.value, {super.key, this.size = 26});

  final int sides;
  final int value;
  final double size;

  static const ink = Color(0xFF10201F);
  static const _white = Color(0xFFF7F7F2);

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.square(size),
      painter: _FacePainter(sides, value, context.palette.muted),
      child: sides == 6
          ? null
          : SizedBox.square(
              dimension: size,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    size * 0.16,
                    // There is more room at the bottom of a triangle.
                    sides == 4 ? size * 0.28 : 0,
                    size * 0.16,
                    0,
                  ),
                  child: FittedBox(
                    child: Text(
                      '$value',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: size * 0.46,
                        height: 1,
                        fontWeight: FontWeight.bold,
                        color: ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );
}

class _FacePainter extends CustomPainter {
  const _FacePainter(this.sides, this.value, this.edge);

  final int sides;
  final int value;
  final Color edge;

  /// The corners of the outline. The other dice are a rounded square.
  int? get _corners => switch (sides) {
    4 => 3,
    8 || 10 => 4,
    12 => 5,
    20 => 6,
    _ => null,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width;
    final fill = Paint()..color = DieFace._white;
    final line = Paint()
      ..color = edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (_corners case final corners?) {
      final outline = Path();
      for (var n = 0; n < corners; n++) {
        final angle = 2 * pi * n / corners - pi / 2;
        final at = Offset(
          side / 2 + cos(angle) * side / 2,
          (sides == 4 ? side * 0.6 : side / 2) + sin(angle) * side / 2,
        );
        n == 0 ? outline.moveTo(at.dx, at.dy) : outline.lineTo(at.dx, at.dy);
      }
      outline.close();
      canvas
        ..drawPath(outline, fill)
        ..drawPath(outline, line);
      return;
    }
    final outline = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1),
      Radius.circular(side * 0.2),
    );
    canvas
      ..drawRRect(outline, fill)
      ..drawRRect(outline, line);
    if (sides != 6) return;
    final dot = Paint()..color = DieFace.ink;
    for (final (x, y) in _dots[value.clamp(1, 6) - 1]) {
      canvas.drawCircle(Offset(x, y) * side, side * 0.09, dot);
    }
  }

  static const _low = 0.27, _mid = 0.5, _high = 0.73;
  static const _dots = [
    [(_mid, _mid)],
    [(_low, _low), (_high, _high)],
    [(_low, _low), (_mid, _mid), (_high, _high)],
    [(_low, _low), (_low, _high), (_high, _low), (_high, _high)],
    [(_low, _low), (_low, _high), (_high, _low), (_high, _high), (_mid, _mid)],
    [
      (_low, _low),
      (_low, _mid),
      (_low, _high),
      (_high, _low),
      (_high, _mid),
      (_high, _high),
    ],
  ];

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.sides != sides || old.value != value || old.edge != edge;
}

/// What fell in one roll: every die, what was added, and the total in large numbers.
class RollCard extends StatefulWidget {
  const RollCard({
    super.key,
    required this.roll,
    required this.name,
    this.nameColour,
    this.picture,
  });

  final DiceRoll roll;

  /// Who rolled.
  final String name;

  /// Null for the usual one.
  final Color? nameColour;

  /// Null in a message, which shows who rolled above it.
  final Widget? picture;

  @override
  State<RollCard> createState() => _RollCardState();
}

class _RollCardState extends State<RollCard> {
  bool _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final RollCard(:roll, :name) = widget;
    final quiet = TextStyle(fontSize: 14, color: palette.muted);
    final isShort = roll.count <= mostDiceShown || _showsAll;
    final whatFor = roll.whatFor.isEmpty ? '' : ' for ${roll.whatFor}';
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Semantics(
            container: true,
            label: rollInWords(roll, name),
            excludeSemantics: true,
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      Row(
                        spacing: 7,
                        children: [
                          ?widget.picture,
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  if (widget.picture == null)
                                    const TextSpan(text: 'Rolled')
                                  else ...[
                                    TextSpan(
                                      text: name,
                                      style: TextStyle(
                                        color:
                                            widget.nameColour ?? palette.text,
                                      ),
                                    ),
                                    const TextSpan(text: ' rolled'),
                                  ],
                                  TextSpan(text: ' ${roll.dice}$whatFor'),
                                ],
                              ),
                              style: quiet,
                            ),
                          ),
                        ],
                      ),
                      if (isShort) _fallen(quiet),
                    ],
                  ),
                ),
                Text(
                  '${roll.total}',
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          if (roll.count > mostDiceShown)
            TextButton(
              onPressed: () => setState(() => _showsAll = !_showsAll),
              child: Text(_showsAll ? 'Show less' : 'Show all ${roll.count}'),
            ),
          if (roll.isHidden)
            ExcludeSemantics(
              child: Row(
                spacing: 6,
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    size: 15,
                    color: palette.muted,
                  ),
                  Expanded(child: Text('Only you see this', style: quiet)),
                ],
              ),
            ),
        ],
      ),
    );
    return CustomPaint(
      foregroundPainter: roll.isHidden
          ? _DashedBorder(palette.muted, palette.corners.topLeft)
          : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: roll.isHidden ? null : palette.panel,
          borderRadius: palette.corners,
        ),
        child: content,
      ),
    );
  }

  Widget _fallen(TextStyle quiet) {
    final DiceRoll(:rolled, :added) = widget.roll;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final part in rolled) ...[
          if (part.isMinus) Text('−', style: quiet),
          for (final face in part.faces) DieFace(part.sides, face),
        ],
        if (added != 0)
          Text('${added < 0 ? '−' : '+'} ${added.abs()}', style: quiet),
      ],
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder(this.colour, this.corner);

  final Color colour;
  final Radius corner;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), corner),
      );
    for (final line in outline.computeMetrics()) {
      for (var at = 0.0; at < line.length; at += 7) {
        canvas.drawPath(line.extractPath(at, at + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.colour != colour || old.corner != corner;
}
