import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../theme/palette.dart';

/// Every board is this large on every device. Places on it are whole numbers, so that all
/// apps draw the same.
const boardSize = Size(16000, 9000);

/// What a board holds at most, so that it stays fast for everyone.
const maxShapes = 3000;

/// The sides of the squares that a board can show. They are the same for everyone, so that
/// people can say how far something is.
const gridStep = 500.0;

const maxBoardPoints = 100000;
const maxStrokePoints = 1000;
const maxTextCharacters = 200;
const maxBoardName = 60;

/// The nearest place on the board.
Offset onBoard(Offset place) => Offset(
  place.dx.clamp(0, boardSize.width).roundToDouble(),
  place.dy.clamp(0, boardSize.height).roundToDouble(),
);

/// The same for everyone, whatever their theme, so that nobody draws something that others
/// can't see.
const boardColour = Color(0xFF1D282A);

/// Around every line and letter, so that each color shows on every picture.
const _edgeColour = Color(0xCC10191B);
const _edge = 18.0;

enum BoardColour {
  white('White', Color(0xFFF4F7F7)),
  yellow('Yellow', Color(0xFFFFD24A)),
  red('Red', Color(0xFFFF8E7A)),
  blue('Blue', Color(0xFF8CC4FF)),
  green('Green', Color(0xFF8AD49B)),
  purple('Purple', Color(0xFFE0B0F5));

  const BoardColour(this.title, this.colour);

  final String title;
  final Color colour;
}

enum BoardWidth {
  thin('Thin', 20, 240),
  medium('Medium', 50, 400),
  thick('Thick', 120, 700);

  const BoardWidth(this.title, this.line, this.text);

  final String title;
  final double line;

  /// The height of letters.
  final double text;
}

/// Something that a person drew. It never changes: it can only be taken away.
@immutable
sealed class BoardShape {
  const BoardShape({
    required this.id,
    required this.author,
    required this.colour,
    required this.width,
  });

  final String id;

  /// The account that drew it.
  final String author;
  final BoardColour colour;
  final BoardWidth width;

  /// How much of [maxBoardPoints] it takes.
  int get size;

  /// Where the person who draws it is.
  Offset get end;

  void paint(Canvas canvas);

  /// Nothing that it paints is outside of this.
  Rect get bounds;

  /// Whether a round eraser touches it.
  bool isTouchedBy(Offset place, double radius);
}

/// A shape made of lines.
sealed class BoardOutline extends BoardShape {
  BoardOutline({
    required super.id,
    required super.author,
    required super.colour,
    required super.width,
  });

  late final Path _path = _makePath();
  late final List<Offset> _corners = _makeCorners();
  late final Rect _bounds = _boundsOf(_corners);

  Path _makePath();

  @override
  late final Rect bounds = _path.getBounds().inflate(width.line / 2 + _edge);

  /// The ends of the straight lines that it is made of, or nearly.
  List<Offset> _makeCorners();

  @override
  void paint(Canvas canvas) {
    final paint = Paint()
      ..color = _edgeColour
      ..style = PaintingStyle.stroke
      ..strokeWidth = width.line + 2 * _edge
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(_path, paint)
      ..drawPath(
        _path,
        paint
          ..color = colour.colour
          ..strokeWidth = width.line,
      );
  }

  @override
  bool isTouchedBy(Offset place, double radius) {
    final reach = radius + width.line / 2;
    if (!_bounds.inflate(reach).contains(place)) return false;
    if (_corners.length == 1) {
      return (place - _corners.single).distance <= reach;
    }
    for (var i = 1; i < _corners.length; i++) {
      if (_distanceTo(place, _corners[i - 1], _corners[i]) <= reach) {
        return true;
      }
    }
    return false;
  }
}

/// A line drawn by hand.
class BoardStroke extends BoardOutline {
  BoardStroke({
    required super.id,
    required super.author,
    required super.colour,
    required super.width,
    required this.points,
  }) : assert(points.isNotEmpty);

  final List<Offset> points;

  @override
  int get size => points.length;

  @override
  Offset get end => points.last;

  @override
  List<Offset> _makeCorners() => points;

  @override
  Path _makePath() {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    // A curve from middle to middle, so that a quick stroke has no corners.
    for (var i = 1; i < points.length - 1; i++) {
      final middle = (points[i] + points[i + 1]) / 2;
      path.quadraticBezierTo(points[i].dx, points[i].dy, middle.dx, middle.dy);
    }
    // To where it already is for a single dot, which the round ends make visible.
    return path..lineTo(points.last.dx, points.last.dy);
  }
}

enum BoardFigureKind { line, arrow, rectangle, ellipse }

/// A line, or a shape that fills the space between two places.
class BoardFigure extends BoardOutline {
  BoardFigure({
    required super.id,
    required super.author,
    required super.colour,
    required super.width,
    required this.kind,
    required this.from,
    required this.to,
  });

  final BoardFigureKind kind;
  final Offset from, to;

  @override
  int get size => 2;

  @override
  Offset get end => to;

  @override
  Path _makePath() => kind == BoardFigureKind.ellipse
      ? (Path()..addOval(Rect.fromPoints(from, to)))
      : (Path()..addPolygon(_makeCorners(), false));

  @override
  List<Offset> _makeCorners() {
    switch (kind) {
      case BoardFigureKind.line:
        return [from, to];
      case BoardFigureKind.arrow:
        final back = from - to;
        if (back.distance == 0) return [from, to];
        final length = min(back.distance / 2, 150 + width.line * 3);
        Offset side(double turn) =>
            to + Offset.fromDirection(back.direction + turn, length);
        return [from, to, side(0.5), to, side(-0.5)];
      case BoardFigureKind.rectangle:
        final box = Rect.fromPoints(from, to);
        return [
          box.topLeft,
          box.topRight,
          box.bottomRight,
          box.bottomLeft,
          box.topLeft,
        ];
      case BoardFigureKind.ellipse:
        const steps = 48;
        final box = Rect.fromPoints(from, to);
        return [
          for (var i = 0; i <= steps; i++)
            box.center +
                Offset(
                  cos(2 * pi * i / steps) * box.width / 2,
                  sin(2 * pi * i / steps) * box.height / 2,
                ),
        ];
    }
  }
}

/// Words on the board.
class BoardText extends BoardShape {
  BoardText({
    required super.id,
    required super.author,
    required super.colour,
    required super.width,
    required this.start,
    required this.words,
  });

  /// Where the person began to write.
  final Offset start;
  final String words;

  /// So that words near the right edge don't turn into a column of single letters.
  static const _leastRoom = 2500.0;

  /// Where the first letter starts, moved so far that all words fit on the board.
  Offset get place => _spot.$1;

  late final (Offset, TextPainter) _spot = () {
    var left = min(start.dx, boardSize.width - _leastRoom);
    final painter = _paintWith(Paint()..color = colour.colour);
    double height() {
      painter.layout(maxWidth: boardSize.width - left);
      return painter.height;
    }

    while (height() > boardSize.height && left > 0) {
      left = max(0, left - 1000);
    }
    final top = max(0.0, min(start.dy, boardSize.height - painter.height));
    return (Offset(left, top), painter);
  }();

  @override
  int get size => words.length;

  @override
  Offset get end => place;

  /// How words look whose letters are [size] high.
  static TextStyle styleOf(double size) => TextStyle(
    fontFamily: Palette.textFont,
    fontSize: size,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
    height: 1.25,
  );

  late final _edges = _paintWith(
    Paint()
      ..color = _edgeColour
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width.text * 0.12,
  )..layout(maxWidth: boardSize.width - place.dx);

  TextPainter _paintWith(Paint paint) => TextPainter(
    text: TextSpan(
      text: words,
      style: styleOf(width.text).copyWith(foreground: paint),
    ),
    textDirection: TextDirection.ltr,
  );

  /// Some letters reach out of their line.
  @override
  late final Rect bounds = (place & _spot.$2.size).inflate(width.text / 2);

  @override
  void paint(Canvas canvas) {
    _edges.paint(canvas, place);
    _spot.$2.paint(canvas, place);
  }

  @override
  bool isTouchedBy(Offset place, double radius) =>
      (this.place & _spot.$2.size).inflate(radius).contains(place);
}

/// A step that changes the board. The server puts them in one order, and every app applies
/// them in that order.
@immutable
sealed class BoardChange {
  const BoardChange(this.id);

  /// The app that made it knows it by this when it comes back from the server.
  final String id;
}

class AddShapes extends BoardChange {
  const AddShapes(super.id, this.shapes);

  final List<BoardShape> shapes;
}

/// Brings back what the same person took away. The server keeps such shapes until the board is
/// cleared, so it needs only their ids, and nobody can change what others drew. It refuses
/// ids from before a clear.
class RestoreShapes extends BoardChange {
  const RestoreShapes(super.id, this.shapes);

  final List<BoardShape> shapes;
}

class RemoveShapes extends BoardChange {
  const RemoveShapes(super.id, this.shapeIds);

  final List<String> shapeIds;
}

class ClearBoard extends BoardChange {
  const ClearBoard(super.id);
}

/// What is on a board, the oldest shape first. Applying the same changes in the same order
/// always gives the same board.
class Board {
  Board([Iterable<BoardShape> shapes = const []]) {
    shapes.forEach(_add);
  }

  final _shapes = <String, BoardShape>{};
  int _points = 0;

  Iterable<BoardShape> get shapes => _shapes.values;

  bool has(BoardShape shape) => _shapes.containsKey(shape.id);

  /// Whether there is no room for another shape of any size.
  bool get isFull =>
      _shapes.length >= maxShapes || _points + maxStrokePoints > maxBoardPoints;

  /// Whether it holds more than any board may.
  bool get isTooLarge => _shapes.length > maxShapes || _points > maxBoardPoints;

  void apply(BoardChange change) {
    switch (change) {
      case AddShapes(:final shapes) || RestoreShapes(:final shapes):
        shapes.forEach(_add);
      case RemoveShapes(:final shapeIds):
        for (final id in shapeIds) {
          _points -= _shapes.remove(id)?.size ?? 0;
        }
      case ClearBoard():
        _shapes.clear();
        _points = 0;
    }
  }

  void _add(BoardShape shape) {
    if (_shapes.containsKey(shape.id)) return;
    _shapes[shape.id] = shape;
    _points += shape.size;
  }
}

Rect _boundsOf(List<Offset> places) {
  var bounds = places.first & Size.zero;
  for (final place in places) {
    bounds = bounds.expandToInclude(place & Size.zero);
  }
  return bounds;
}

/// From [place] to the nearest point of the line between [a] and [b].
double _distanceTo(Offset place, Offset a, Offset b) {
  final line = b - a, toPlace = place - a;
  if (line.distanceSquared == 0) return toPlace.distance;
  final along =
      (toPlace.dx * line.dx + toPlace.dy * line.dy) / line.distanceSquared;
  return (toPlace - line * along.clamp(0, 1).toDouble()).distance;
}

/// Draws a board on a [canvas] whose units are those of the board.
void paintBoard(
  Canvas canvas,
  Iterable<BoardShape> shapes, {
  ui.Image? background,
  bool hasGrid = false,
}) {
  final all = Offset.zero & boardSize;
  canvas
    ..clipRect(all)
    ..drawRect(all, Paint()..color = boardColour);
  if (background != null) {
    paintImage(
      canvas: canvas,
      rect: all,
      image: background,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
  }
  if (hasGrid) {
    final line = Paint()
      ..color = const Color(0x40A9B7B9)
      ..strokeWidth = 8;
    for (var x = gridStep; x < boardSize.width; x += gridStep) {
      canvas.drawLine(Offset(x, 0), Offset(x, boardSize.height), line);
    }
    for (var y = gridStep; y < boardSize.height; y += gridStep) {
      canvas.drawLine(Offset(0, y), Offset(boardSize.width, y), line);
    }
  }
  for (final shape in shapes) {
    shape.paint(canvas);
  }
}

/// The board as a PNG file.
Future<Uint8List> pictureOfBoard(
  Iterable<BoardShape> shapes, {
  ui.Image? background,
  bool hasGrid = false,
  int width = 1920,
}) async {
  final scale = width / boardSize.width;
  final recorder = ui.PictureRecorder();
  paintBoard(
    Canvas(recorder)..scale(scale),
    shapes,
    background: background,
    hasGrid: hasGrid,
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      width,
      (boardSize.height * scale).round(),
    );
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
