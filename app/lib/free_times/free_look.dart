import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'free_times.dart';

/// How marks and numbers look. Color never says it alone.
extension FreeLook on Palette {
  bool get _isLight => brightness == Brightness.light;

  Color get freeColour =>
      _isLight ? const Color(0xFF0B6B5E) : const Color(0xFF86DFD0);

  /// More people are brighter, or darker in a light theme. [share] goes from 0 to 1.
  Color countColour(double share) => share == 0
      ? Color.lerp(panel, line, 0.35)!
      : Color.lerp(
          panel,
          _isLight ? const Color(0xFF0A5875) : const Color(0xFF4FB3CF),
          0.2 + 0.8 * share,
        )!;

  /// Black or white alone can be too weak on a color in the middle.
  Color inkOnCount(Color back) => Palette.signOn(back, Palette.inkOn(back));
}

String markText(FreeMark mark) => switch (mark) {
  FreeMark.free => 'Free',
  FreeMark.ifNeedBe => 'If need be',
  FreeMark.not => 'Not free',
};

/// A box with a mark: a tick, stripes, or empty. [child] stands in it.
class MarkBox extends StatelessWidget {
  const MarkBox(this.mark, {super.key, this.child});

  final FreeMark mark;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = palette.freeColour;
    final ink = mark == FreeMark.free ? Palette.inkOn(colour) : palette.text;
    final tick = mark == FreeMark.free
        ? Icon(Icons.check, size: 14, color: ink)
        : null;
    return CustomPaint(
      painter: mark == FreeMark.ifNeedBe
          ? _Stripes(colour, palette.main)
          : null,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: switch (mark) {
            FreeMark.free => colour,
            FreeMark.ifNeedBe => null,
            FreeMark.not => palette.line.withValues(alpha: 0.35),
          },
          border: Border.all(
            color: mark == FreeMark.not ? palette.muted : colour,
            width: mark == FreeMark.not ? 0.6 : 1,
          ),
          borderRadius: BorderRadius.circular(3),
        ),
        child: child == null
            ? tick
            : DefaultTextStyle.merge(
                style: TextStyle(
                  color: ink,
                  fontWeight: mark == FreeMark.free ? FontWeight.bold : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    ?tick,
                    Flexible(
                      child: ColoredBox(
                        // Text can't be read on stripes.
                        color: mark == FreeMark.ifNeedBe
                            ? palette.main
                            : Colors.transparent,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: child,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Stripes extends CustomPainter {
  const _Stripes(this.colour, this.back);

  final Color colour, back;

  @override
  void paint(Canvas canvas, Size size) {
    final area = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(3),
    );
    canvas
      ..save()
      ..clipRRect(area)
      ..drawRRect(area, Paint()..color = back);
    final line = Paint()
      ..color = colour
      ..strokeWidth = 3;
    for (var x = 0.0; x < size.width + size.height; x += 9) {
      canvas.drawLine(Offset(x, 0), Offset(x - size.height, size.height), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Stripes old) => old.colour != colour || old.back != back;
}

/// How many are free at a half hour, such as "5+1".
class CountBox extends StatelessWidget {
  const CountBox(
    this.count, {
    super.key,
    required this.most,
    required this.isChosen,
    this.time,
  });

  final ({int free, int ifNeedBe}) count;

  /// The highest number of people who are free at any time.
  final int most;
  final bool isChosen;

  /// Stands above the number, where no column says it.
  final Widget? time;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (:free, :ifNeedBe) = count;
    final back = palette.countColour(most == 0 ? 0 : free / most);
    final ink = palette.inkOnCount(back);
    final number = Text.rich(
      TextSpan(
        text: free > 0 || ifNeedBe > 0 ? '$free' : '',
        children: [
          if (ifNeedBe > 0)
            TextSpan(text: '+$ifNeedBe', style: const TextStyle(fontSize: 12)),
        ],
      ),
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: 14,
        color: ink,
        fontWeight: free > 0 && free == most ? FontWeight.bold : null,
      ),
    );
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: back,
        border: isChosen ? Border.all(color: palette.warning, width: 3) : null,
        borderRadius: BorderRadius.circular(3),
      ),
      child: switch (time) {
        final time? => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 14, color: ink),
              child: time,
            ),
            number,
          ],
        ),
        null => number,
      },
    );
  }
}
