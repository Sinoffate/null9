import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'health_text.dart';

typedef HealthPoint = ({DateTime at, double value});

/// The colour of bars and lines about the machine, on [back].
Color measureColour(Palette palette, Color back) {
  final colour = palette.brightness == Brightness.dark
      ? const Color(0xFF3F95DD)
      : const Color(0xFF1C6FC0);
  // What WCAG asks of shapes. A theme can be anything.
  return contrast(colour, back) < 3 ? palette.text : colour;
}

/// The lowest round number for the top of an axis, whose half is round too.
double topOf(double most, {double least = 2}) {
  if (most <= least) return least;
  final step = pow(10, (log(most) / ln10).floor()).toDouble();
  return [1, 2, 4, 6, 8, 10]
      .map((count) => count * step)
      .firstWhere((top) => top >= most * (1 - 1e-9), orElse: () => 20 * step);
}

/// One number over the last 7 days. Pointing at it says what it was then.
class HealthChart extends StatefulWidget {
  const HealthChart({
    super.key,
    required this.title,
    required this.unit,
    required this.points,
    required this.until,
    this.warnsAt,
  });

  static const span = Duration(days: 7);

  /// Over more time without a point, the server was off, and the line has a gap.
  static const longestStep = Duration(minutes: 25);

  final String title;
  final String unit;
  final List<HealthPoint> points;

  /// The right end of the chart.
  final DateTime until;

  /// Where a warning comes.
  final double? warnsAt;

  @override
  State<HealthChart> createState() => _HealthChartState();
}

class _HealthChartState extends State<HealthChart> {
  static const _height = 112.0;

  HealthPoint? _pointed;

  void _point(Offset at, _Plot plot) {
    HealthPoint? nearest;
    if (at.dx >= plot.area.left - 12 && at.dx <= plot.area.right + 12) {
      for (final point in widget.points) {
        final distance = (plot.x(point.at) - at.dx).abs();
        if (nearest == null || distance <= (plot.x(nearest.at) - at.dx).abs()) {
          nearest = point;
        }
      }
    }
    if (nearest != _pointed) setState(() => _pointed = nearest);
  }

  void _leave() => setState(() => _pointed = null);

  String get _summary {
    final values = [for (final point in widget.points) point.value];
    return '${widget.title}, the last 7 days: now ${numberText(values.last)}, '
        'between ${numberText(values.reduce(min))} and '
        '${numberText(values.reduce(max))} ${widget.unit}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pointed = _pointed;
    final small = TextStyle(
      fontFamily: palette.font,
      fontSize: 13,
      color: palette.muted,
    );
    return Semantics(
      label: _summary,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                if (pointed == null)
                  Text(widget.unit, style: small)
                else
                  Text(
                    '${momentText(context, pointed.at)}, '
                    '${numberText(pointed.value)}',
                    style: small.copyWith(
                      color: palette.text,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            LayoutBuilder(
              builder: (context, box) {
                final plot = _Plot(
                  size: Size(box.maxWidth, _height + 20),
                  points: widget.points,
                  until: widget.until,
                  warnsAt: widget.warnsAt,
                  small: small,
                  scaler: MediaQuery.textScalerOf(context),
                );
                return MouseRegion(
                  onHover: (event) => _point(event.localPosition, plot),
                  onExit: (_) => _leave(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (tap) => _point(tap.localPosition, plot),
                    onHorizontalDragUpdate: (drag) =>
                        _point(drag.localPosition, plot),
                    child: CustomPaint(
                      size: plot.size,
                      painter: _ChartPainter(
                        plot,
                        pointed: pointed,
                        line: measureColour(palette, palette.main),
                        palette: palette,
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Such as "Tue 14:30".
String momentText(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final at = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${dayName(local)} $at';
}

/// Like [momentText], but with the date for what is so long ago that the day could be another.
String dateText(BuildContext context, DateTime time) =>
    DateTime.now().difference(time) < const Duration(days: 6)
    ? momentText(context, time)
    : MaterialLocalizations.of(context).formatShortDate(time.toLocal());

String dayName(DateTime day) =>
    const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][day.weekday - 1];

/// Where everything goes.
class _Plot {
  _Plot({
    required this.size,
    required this.points,
    required this.until,
    required this.warnsAt,
    required this.small,
    required this.scaler,
  }) : top = topOf(points.map((point) => point.value).reduce(max)) {
    numbers = [
      for (final part in const [1.0, 0.5, 0.0]) write(numberText(top * part)),
    ];
    final left = numbers.map((text) => text.width).reduce(max) + 8;
    // Room for half a number above, for the days below, and for the dot at the end.
    area = Rect.fromLTRB(
      left,
      numbers.first.height / 2,
      size.width - 6,
      size.height - numbers.first.height - 4,
    );
  }

  final Size size;
  final List<HealthPoint> points;
  final DateTime until;
  final double? warnsAt;
  final TextStyle small;
  final TextScaler scaler;
  final double top;
  late final List<TextPainter> numbers;
  late final Rect area;

  TextPainter write(String text) => TextPainter(
    text: TextSpan(text: text, style: small.copyWith(fontSize: 12)),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();

  double x(DateTime at) =>
      area.right -
      until.difference(at).inSeconds / HealthChart.span.inSeconds * area.width;

  double y(double value) => area.bottom - value / top * area.height;
}

class _ChartPainter extends CustomPainter {
  const _ChartPainter(
    this.plot, {
    required this.pointed,
    required this.line,
    required this.palette,
  });

  final _Plot plot;
  final HealthPoint? pointed;
  final Color line;
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final area = plot.area;
    final hairline = Paint()
      ..color = palette.line
      ..strokeWidth = 1;
    for (final (i, number) in plot.numbers.indexed) {
      final y = area.top + area.height * i / 2;
      canvas.drawLine(Offset(area.left, y), Offset(area.right, y), hairline);
      number.paint(
        canvas,
        Offset(area.left - 8 - number.width, y - number.height / 2),
      );
    }
    _days(canvas);
    if (plot.warnsAt case final warnsAt? when warnsAt <= plot.top) {
      _limit(canvas, plot.y(warnsAt));
    }
    _line(canvas);
    if (pointed case final pointed?) {
      final x = plot.x(pointed.at);
      canvas.drawLine(
        Offset(x, area.top),
        Offset(x, area.bottom),
        hairline..color = palette.muted,
      );
      _dot(canvas, pointed);
    }
  }

  /// The name of each day, in the middle of it.
  void _days(Canvas canvas) {
    final area = plot.area;
    final end = plot.until.toLocal();
    for (var back = 0; back <= HealthChart.span.inDays; back++) {
      final from = DateTime(end.year, end.month, end.day - back);
      final til = DateTime(end.year, end.month, end.day - back + 1);
      final left = max(plot.x(from), area.left);
      final right = min(plot.x(til), area.right);
      final name = plot.write(dayName(from));
      if (right - left < name.width) continue;
      name.paint(
        canvas,
        Offset((left + right - name.width) / 2, area.bottom + 4),
      );
    }
  }

  void _limit(Canvas canvas, double y) {
    final area = plot.area;
    final dash = Paint()
      ..color = palette.muted
      ..strokeWidth = 1.5;
    for (var x = area.left; x < area.right; x += 10) {
      canvas.drawLine(Offset(x, y), Offset(min(x + 6, area.right), y), dash);
    }
    final name = plot.write('Warns here');
    final isRoomBelow = y + name.height + 2 < area.bottom;
    name.paint(
      canvas,
      Offset(area.left + 4, isRoomBelow ? y + 2 : y - name.height - 2),
    );
  }

  void _line(Canvas canvas) {
    final path = Path();
    DateTime? last;
    for (final point in plot.points) {
      final to = Offset(plot.x(point.at), plot.y(point.value));
      last == null || point.at.difference(last) > HealthChart.longestStep
          ? path.moveTo(to.dx, to.dy)
          : path.lineTo(to.dx, to.dy);
      last = point.at;
    }
    canvas
      ..save()
      ..clipRect(plot.area.inflate(2))
      ..drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..restore();
    _dot(canvas, plot.points.last);
  }

  void _dot(Canvas canvas, HealthPoint point) {
    final at = Offset(plot.x(point.at), plot.y(point.value));
    canvas
      ..drawCircle(at, 6, Paint()..color = palette.main)
      ..drawCircle(at, 4, Paint()..color = line);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.pointed != pointed ||
      old.line != line ||
      old.palette != palette ||
      old.plot.size != plot.size ||
      old.plot.scaler != plot.scaler ||
      old.plot.until != plot.until ||
      old.plot.warnsAt != plot.warnsAt ||
      old.plot.points != plot.points;
}
