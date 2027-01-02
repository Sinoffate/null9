import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:screenshot/screenshot.dart';

/// What a person can put on a picture.
enum MarkKind {
  arrow('Arrow'),
  box('Box'),
  pen('Pen'),
  text('Text'),
  cover('Cover');

  const MarkKind(this.title);

  final String title;
}

/// One thing on a picture. Every place is in the picture's own pixels.
@immutable
class Mark {
  const Mark(this.kind, this.points, {required this.color, this.text = ''});

  final MarkKind kind;

  /// Where an arrow starts and ends, two corners of a box or a cover, the way of a pen, or the
  /// top left of a text.
  final List<Offset> points;
  final Color color;
  final String text;

  Mark moved(Offset by) => _at([for (final point in points) point + by]);

  /// The same with its last point somewhere else.
  Mark stretched(Offset by) => switch (kind) {
    MarkKind.pen || MarkKind.text => this,
    _ => _at([points.first, points.last + by]),
  };

  Mark endingAt(Offset point) =>
      _at(kind == MarkKind.pen ? [...points, point] : [points.first, point]);

  Mark _at(List<Offset> points) => Mark(kind, points, color: color, text: text);

  /// The space it takes up, without the width of its lines.
  Rect areaIn(Size picture) {
    if (kind == MarkKind.text) {
      final words = _words(this, picture);
      final area = points.first & words.size;
      words.dispose();
      return area;
    }
    var area = Rect.fromPoints(points.first, points.first);
    for (final point in points) {
      area = area.expandToInclude(Rect.fromPoints(point, point));
    }
    return area;
  }

  /// A press without a drag makes something that nobody can see.
  bool get isTooSmall => switch (kind) {
    MarkKind.text => text.trim().isEmpty,
    MarkKind.pen => points.length < 2,
    MarkKind.arrow => (points.last - points.first).distance < 4,
    MarkKind.box || MarkKind.cover =>
      Rect.fromPoints(points.first, points.last).longestSide < 4,
  };

  /// The pixels that a cover hides, whole ones only.
  Rectangle<int> get covered {
    final area = Rect.fromPoints(points.first, points.last);
    final left = area.left.floor(), top = area.top.floor();
    return Rectangle(
      left,
      top,
      area.right.ceil() - left,
      area.bottom.ceil() - top,
    );
  }
}

/// The colors to draw with. Each can be told from the others without seeing color, by name.
const markColors = {
  'Red': Color(0xFFE5342B),
  'Yellow': Color(0xFFFFD21F),
  'Green': Color(0xFF2FB457),
  'Blue': Color(0xFF2F7DE1),
  'White': Color(0xFFFFFFFF),
  'Black': Color(0xFF000000),
};

/// How wide lines are on a picture of this size.
double lineWidth(Size picture) => (picture.shortestSide / 160).clamp(3, 16);

/// Longer text runs off most pictures.
const longestText = 200;

TextPainter _words(Mark mark, Size picture) {
  final size = lineWidth(picture) * 6;
  final isDark = mark.color.computeLuminance() < 0.3;
  return TextPainter(
    text: TextSpan(
      text: mark.text,
      style: TextStyle(
        fontFamily: 'Atkinson Hyperlegible Next',
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: mark.color,
        // So that it can be read on anything.
        shadows: [
          for (final way in const [
            Offset(1, 1),
            Offset(-1, 1),
            Offset(1, -1),
            Offset(-1, -1),
          ])
            Shadow(
              offset: way * (size / 24),
              color: isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
            ),
        ],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: max(picture.width, 1));
}

/// Draws [marks] in their order, on a canvas where one unit is one pixel of the picture.
void paintMarks(Canvas canvas, Iterable<Mark> marks, Size picture) {
  final width = lineWidth(picture);
  for (final mark in marks) {
    final line = Paint()
      ..color = mark.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (mark.kind) {
      case MarkKind.cover:
        final part = mark.covered;
        // Whole pixels, or what is below would shine through at the edges.
        canvas.drawRect(
          Rect.fromLTWH(
            part.left.toDouble(),
            part.top.toDouble(),
            part.width.toDouble(),
            part.height.toDouble(),
          ),
          Paint()
            ..color = mark.color
            ..isAntiAlias = false,
        );
      case MarkKind.box:
        canvas.drawRect(
          Rect.fromPoints(mark.points.first, mark.points.last),
          line,
        );
      case MarkKind.arrow:
        final to = mark.points.last;
        final way = to - mark.points.first;
        final head = min(way.distance / 2, width * 5);
        canvas.drawLine(mark.points.first, to, line);
        for (final turn in const [2.6, -2.6]) {
          canvas.drawLine(
            to,
            to + Offset.fromDirection(way.direction + turn, head),
            line,
          );
        }
      case MarkKind.pen:
        final path = Path()..moveTo(mark.points.first.dx, mark.points.first.dy);
        for (final point in mark.points.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(path, line);
      case MarkKind.text:
        final words = _words(mark, picture);
        words.paint(canvas, mark.points.first);
        words.dispose();
    }
  }
}

/// A picture that someone is marking up.
class Drawing extends ChangeNotifier {
  Drawing(this.pixels);

  final Pixels pixels;

  Size get size => Size(pixels.width.toDouble(), pixels.height.toDouble());

  var _marks = const <Mark>[];
  final _before = <List<Mark>>[];
  final _after = <List<Mark>>[];

  List<Mark> get marks => _marks;
  bool get canUndo => _before.isNotEmpty;
  bool get canRedo => _after.isNotEmpty;

  /// The mark that the keys move. Null for none.
  int? get chosen => _chosen;
  int? _chosen;
  set chosen(int? index) {
    if (index == _chosen) return;
    _chosen = index;
    notifyListeners();
  }

  void _become(List<Mark> marks, int? chosen) {
    _smallSteps = null;
    _before.add(_marks);
    _after.clear();
    _marks = List.unmodifiable(marks);
    _chosen = chosen;
    notifyListeners();
  }

  void add(Mark mark) {
    if (!mark.isTooSmall) _become([..._marks, mark], _marks.length);
  }

  /// Puts [mark] in place of the one at [index]. Several in a row with [isSmall] are one step
  /// back, as when someone holds an arrow key.
  void change(int index, Mark mark, {bool isSmall = false}) {
    final steps = _before.length;
    final goesOn = isSmall && _smallSteps == (index, steps);
    _become([..._marks]..[index] = mark, index);
    if (goesOn) _before.removeLast();
    _smallSteps = isSmall ? (index, _before.length) : null;
  }

  /// The mark that was last changed a little, and how many steps there were after it.
  (int, int)? _smallSteps;

  void remove(int index) => _become([..._marks]..removeAt(index), null);

  void undo() => _step(_before, _after);
  void redo() => _step(_after, _before);

  void _step(List<List<Mark>> from, List<List<Mark>> to) {
    if (from.isEmpty) return;
    _smallSteps = null;
    to.add(_marks);
    _marks = from.removeLast();
    _chosen = null;
    notifyListeners();
  }

  /// The newest mark at [point], with some room around it, or null.
  int? markAt(Offset point, double room) {
    for (var i = _marks.length - 1; i >= 0; i--) {
      if (_marks[i].areaIn(size).inflate(room).contains(point)) return i;
    }
    return null;
  }

  /// The finished picture as a PNG. What is below a cover is gone from the pixels before
  /// anything is drawn, so it can't be in the file in any form.
  Future<Uint8List> render() async {
    final clean = pixels.covered([
      for (final mark in _marks)
        if (mark.kind == MarkKind.cover)
          Cover(
            mark.covered,
            red: (mark.color.r * 255).round(),
            green: (mark.color.g * 255).round(),
            blue: (mark.color.b * 255).round(),
          ),
    ]);
    final below = await imageOf(clean);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawImage(below, Offset.zero, Paint());
    // Covers again, in their place among the others: one can hide a text from before.
    paintMarks(canvas, _marks, size);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(pixels.width, pixels.height);
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('No picture');
        return Uint8List.sublistView(png);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
      below.dispose();
    }
  }
}

/// The same picture, to draw with.
Future<ui.Image> imageOf(Pixels pixels) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels.bytes,
    pixels.width,
    pixels.height,
    ui.PixelFormat.rgba8888,
    done.complete,
  );
  return done.future;
}

/// The pixels of [image].
Future<Pixels> pixelsOf(ui.Image image) async {
  final bytes = await image.toByteData();
  if (bytes == null) throw StateError('No pixels');
  return Pixels(image.width, image.height, Uint8List.sublistView(bytes));
}
