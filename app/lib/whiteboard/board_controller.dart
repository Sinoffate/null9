import 'dart:math';

import 'package:flutter/widgets.dart';

import '../random_id.dart';
import 'board.dart';

enum BoardTool {
  /// Moves only what this person sees.
  move,
  pen,
  line,
  arrow,
  rectangle,
  ellipse,
  text,
  eraser,
  pointer,
}

/// Where someone points, and since when.
typedef PointedAt = ({Offset place, DateTime at});

/// How long a place that someone pointed at stays visible.
const pointerFade = Duration(seconds: 2);

/// How long the name of someone stays after they stop drawing or pointing.
const nameStays = Duration(seconds: 3);

/// Holds one board: what the server has confirmed, and on top of that what this person drew
/// a moment ago.
class BoardController extends ChangeNotifier {
  /// [send] passes a change on to the server, which answers with [receive] or [refuse].
  BoardController({
    required this.me,
    required this.send,
    Iterable<BoardShape> shapes = const [],
    this._mayDraw = true,
    this._mayClear = false,
    DateTime Function()? now,
  }) : _board = Board(shapes),
       _now = now ?? DateTime.now;

  /// The account of this person.
  final String me;
  final void Function(BoardChange change) send;
  final DateTime Function() _now;

  /// Whether this person may take away what others drew.
  bool get mayClear => _mayClear;
  bool _mayClear;
  set mayClear(bool may) {
    if (may == _mayClear) return;
    _mayClear = may;
    notifyListeners();
  }

  bool _mayDraw;
  bool get mayDraw => _mayDraw;
  set mayDraw(bool may) {
    if (may == _mayDraw) return;
    if (!may) cancel();
    _mayDraw = may;
    notifyListeners();
  }

  bool _isConnected = true;

  /// While the connection is lost, nobody can draw something that others would miss.
  bool get isConnected => _isConnected;
  set isConnected(bool isConnected) {
    if (isConnected == _isConnected) return;
    if (!isConnected) cancel();
    _isConnected = isConnected;
    notifyListeners();
  }

  /// Whether the tools work right now.
  bool get canDraw => mayDraw && isConnected;

  /// Moderators may take things away without being allowed to draw.
  bool get mayErase => mayDraw || mayClear;

  /// The same for one tool.
  bool canUse(BoardTool tool) =>
      isConnected && (tool == BoardTool.eraser ? mayErase : mayDraw);

  Board _board;

  /// Sent, and not confirmed yet. After the connection was lost, they are sent again.
  List<BoardChange> get pending => List.unmodifiable(_pending);
  final _pending = <BoardChange>[];

  /// What the eraser touched since it was put down.
  final _erased = <String, BoardShape>{};

  Board? _shown;
  Board get _all {
    if (_shown case final shown?) return shown;
    if (_pending.isEmpty) return _shown = _board;
    final shown = Board(_board.shapes);
    _pending.forEach(shown.apply);
    return _shown = shown;
  }

  /// Everything to show that is finished, the oldest first.
  Iterable<BoardShape> get shapes => _erased.isEmpty && _rewritten == null
      ? _all.shapes
      : _all.shapes.where(
          (shape) =>
              !_erased.containsKey(shape.id) && shape.id != _rewritten?.id,
        );

  BoardText? _rewritten;

  /// The words that this person is changing. They are hidden, because a field shows them.
  set rewritten(BoardText? text) {
    _rewritten = text;
    notifyListeners();
  }

  bool get isFull => _all.isFull;

  /// Whether the server let more onto it than any board may hold.
  bool get isTooLarge => _board.isTooLarge;

  /// Tells about [drafts] and [trails], which change many times a second.
  Listenable get live => _live;
  final _live = _News();

  final _drafts = <String, BoardShape>{};
  final _trails = <String, List<PointedAt>>{};
  final _seen = <String, PointedAt>{};
  ({String author, PointedAt at})? _denied;

  /// What people are drawing right now, by their account.
  Map<String, BoardShape> get drafts => _drafts;

  /// Where people point, by their account, the oldest place first.
  Map<String, List<PointedAt>> get trails => _trails;

  /// Where others drew or pointed last, by their account.
  Map<String, PointedAt> get seen => _seen;

  /// The person tried to erase something at this place that someone else drew.
  ({String author, PointedAt at})? get denied => _denied;

  BoardTool _tool = BoardTool.pen;
  BoardTool get tool => _tool;
  set tool(BoardTool tool) {
    cancel();
    _tool = tool;
    notifyListeners();
  }

  BoardColour _colour = BoardColour.white;
  BoardColour get colour => _colour;
  set colour(BoardColour colour) {
    _colour = colour;
    notifyListeners();
  }

  BoardWidth _width = BoardWidth.medium;
  BoardWidth get width => _width;
  set width(BoardWidth width) {
    _width = width;
    notifyListeners();
  }

  // What the person can undo.

  final _done = <_Step>[];
  final _undone = <_Step>[];
  static const _mostSteps = 200;

  bool get canUndo => canUse(BoardTool.eraser) && _done.isNotEmpty;
  bool get canRedo => canUse(BoardTool.eraser) && _undone.isNotEmpty;

  void undo() {
    cancel();
    if (!canUndo) return;
    final step = _done.removeLast();
    _undone.add(step);
    _exchange(remove: step.added, add: step.removed);
  }

  void redo() {
    cancel();
    if (!canRedo) return;
    final step = _undone.removeLast();
    _done.add(step);
    _exchange(remove: step.removed, add: step.added);
  }

  void _exchange({
    required List<BoardShape> remove,
    required List<BoardShape> add,
  }) {
    if (remove.isNotEmpty) {
      _make(RemoveShapes(randomId(), [for (final shape in remove) shape.id]));
    }
    if (add.isNotEmpty) _make(RestoreShapes(randomId(), add));
  }

  void _remember(_Step step) {
    _done.add(step);
    if (_done.length > _mostSteps) _done.removeAt(0);
    _undone.clear();
  }

  // Drawing.

  Offset? _start, _last;
  bool _isDown = false;

  /// The parts of the stroke that is being drawn which were too long for one shape.
  final _parts = <BoardShape>[];

  /// Puts the tool down on the board.
  void begin(Offset place) {
    cancel();
    if (!canUse(tool) || tool == BoardTool.text || tool == BoardTool.move) {
      return;
    }
    if (isFull && tool != BoardTool.eraser && tool != BoardTool.pointer) return;
    _isDown = true;
    final start = _start = _last = onBoard(place);
    switch (tool) {
      case BoardTool.pen:
        _draft(_stroke([start]));
      case BoardTool.eraser:
        _erase(start, start);
      case BoardTool.pointer:
        point(me, start);
      case _:
        break;
    }
  }

  /// The person is closer to the last place than this many units of the board. It is about
  /// 2 pixels on a large screen, and keeps strokes small.
  static const _leastStep = 20.0;

  /// Goes on to [place]. With [isEven], lines go straight or slanted, and shapes get equal
  /// sides.
  void move(Offset place, {bool isEven = false}) {
    if (!_isDown) return;
    final isFigure =
        tool.index >= BoardTool.line.index &&
        tool.index <= BoardTool.ellipse.index;
    final to = onBoard(isEven && isFigure ? _even(place) : place);
    final last = _last!;
    if (to == last) return;
    switch (tool) {
      case BoardTool.pen:
        if ((to - last).distance < _leastStep) return;
        final points = (_drafts[me]! as BoardStroke).points;
        if (points.length < maxStrokePoints) {
          _draft(_stroke([...points, to], id: _drafts[me]!.id));
        } else {
          final part = _drafts.remove(me)!;
          _parts.add(part);
          _make(AddShapes(randomId(), [part]));
          if (isFull) return end();
          _draft(_stroke([last, to]));
        }
      case BoardTool.line ||
          BoardTool.arrow ||
          BoardTool.rectangle ||
          BoardTool.ellipse:
        _draft(
          BoardFigure(
            id: _drafts[me]?.id ?? randomId(),
            author: me,
            colour: colour,
            width: width,
            kind: switch (tool) {
              BoardTool.arrow => BoardFigureKind.arrow,
              BoardTool.rectangle => BoardFigureKind.rectangle,
              BoardTool.ellipse => BoardFigureKind.ellipse,
              _ => BoardFigureKind.line,
            },
            from: _start!,
            to: to,
          ),
        );
      case BoardTool.eraser:
        _erase(last, to);
      case BoardTool.pointer:
        point(me, to);
      case BoardTool.text || BoardTool.move:
        break;
    }
    _last = to;
  }

  Offset _even(Offset place) {
    final way = place - _start!;
    if (tool == BoardTool.line || tool == BoardTool.arrow) {
      final turn = (way.direction / (pi / 4)).round() * pi / 4;
      return _start! + Offset.fromDirection(turn, way.distance);
    }
    final side = max(way.dx.abs(), way.dy.abs());
    return _start! +
        Offset(way.dx < 0 ? -side : side, way.dy < 0 ? -side : side);
  }

  /// Lifts the tool off the board.
  void end() {
    if (!_isDown) return;
    _isDown = false;
    if (_erased.isNotEmpty) {
      final erased = _erased.values.toList();
      _erased.clear();
      _remember((added: const [], removed: erased));
      _exchange(remove: erased, add: const []);
    }
    final draft = _drafts.remove(me);
    // Others may have filled the board in the meantime.
    final last = isFull ? null : draft;
    final added = [..._parts, ?last];
    _parts.clear();
    if (added.isNotEmpty) _remember((added: added, removed: const []));
    if (last != null) _make(AddShapes(randomId(), [last]));
    _live.tell();
    notifyListeners();
  }

  /// Takes back what the person is drawing, such as when they put down a second finger to
  /// zoom.
  void cancel() {
    if (!_isDown) return;
    _isDown = false;
    _erased.clear();
    _drafts.remove(me);
    final parts = _parts.toList();
    _parts.clear();
    if (parts.isNotEmpty) _exchange(remove: parts, add: const []);
    _live.tell();
    _changed();
  }

  /// The words at [place] that this person wrote, if there are any.
  BoardText? ownTextAt(Offset place) => shapes
      .whereType<BoardText>()
      .where((text) => text.author == me && text.isTouchedBy(place, 40))
      .lastOrNull;

  /// Puts [words] on the board, in place of [old] if there is one. Without words, only [old]
  /// goes away. Answers whether that worked, so that nobody loses words that can't go on the
  /// board right now.
  bool write(Offset place, String words, {BoardText? old}) {
    final text = cutWords(words.trim());
    if (text == (old?.words ?? '')) return true;
    if (!canDraw) return false;
    // Others may have taken the old words away while this person wrote.
    final gone = [if (old != null && _all.has(old)) old];
    if (isFull && gone.isEmpty && text.isNotEmpty) return false;
    final added = [
      if (text.isNotEmpty)
        BoardText(
          id: randomId(),
          author: me,
          colour: old?.colour ?? colour,
          width: old?.width ?? width,
          start: old?.place ?? onBoard(place),
          words: text,
        ),
    ];
    _remember((added: added, removed: gone));
    if (gone.isNotEmpty) _make(RemoveShapes(randomId(), [old!.id]));
    if (added.isNotEmpty) _make(AddShapes(randomId(), added));
    return true;
  }

  void clear() {
    if (!mayClear || !isConnected) return;
    cancel();
    _make(ClearBoard(randomId()));
  }

  BoardStroke _stroke(List<Offset> points, {String? id}) => BoardStroke(
    id: id ?? randomId(),
    author: me,
    colour: colour,
    width: width,
    points: points,
  );

  void _draft(BoardShape shape) {
    _drafts[me] = shape;
    _live.tell();
  }

  /// The size of the eraser.
  static const eraserRadius = 100.0;

  /// Wipes along a line, so that a quick move misses nothing.
  void _erase(Offset from, Offset to) {
    final steps = ((to - from).distance / eraserRadius).ceil().clamp(1, 1000);
    final before = _erased.length;
    for (final shape in _all.shapes) {
      if (_erased.containsKey(shape.id)) continue;
      for (var i = 0; i <= steps; i++) {
        final place = Offset.lerp(from, to, i / steps)!;
        if (!shape.isTouchedBy(place, eraserRadius)) continue;
        if (shape.author == me || mayClear) {
          _erased[shape.id] = shape;
        } else {
          _denied = (author: shape.author, at: (place: place, at: _now()));
          _live.tell();
        }
        break;
      }
    }
    if (_erased.length != before) notifyListeners();
  }

  // The server and other people.

  void _make(BoardChange change) {
    _pending.add(change);
    if (change is ClearBoard) _forgetSteps();
    _changed();
    send(change);
  }

  /// A change that the server has put in its order, from anyone, this person included.
  void receive(BoardChange change) {
    final own = _pending.where((own) => own.id == change.id).firstOrNull;
    _pending.remove(own);
    // One's own shapes stay the same objects, so that they are not drawn again.
    _board.apply(own ?? change);
    if (change is ClearBoard && own == null) _forgetSteps();
    if (change is AddShapes) {
      final ids = {for (final shape in change.shapes) shape.id};
      _drafts.removeWhere(
        (author, draft) => author != me && ids.contains(draft.id),
      );
      _live.tell();
    }
    _changed();
  }

  /// Nobody can bring back what was there before a clear.
  void _forgetSteps() {
    _done.clear();
    _undone.clear();
    _parts.clear();
    _erased.clear();
  }

  /// The server did not take the change with this [id], so nobody else sees it.
  void refuse(String id) {
    _pending.removeWhere((own) => own.id == id);
    _changed();
  }

  /// Starts over with all that the server has, after the connection was lost.
  void reset(Iterable<BoardShape> shapes) {
    cancel();
    final before = _board;
    _board = Board(shapes);
    // If nothing is left of the old board, someone may have cleared it.
    if (!before.shapes.any(_board.has)) {
      _forgetSteps();
      _pending.removeWhere((change) => change is RestoreShapes);
    }
    _drafts.removeWhere((author, _) => author != me);
    _live.tell();
    _changed();
  }

  /// Someone else is drawing [shape], or stopped without finishing it.
  void showDraft(String author, BoardShape? shape) {
    if (author == me) return;
    if (shape == null) {
      _drafts.remove(author);
    } else {
      _drafts[author] = shape;
      _see(author, shape.end);
    }
    _live.tell();
  }

  /// Someone points at [place].
  void point(String author, Offset place) {
    dropOld();
    (_trails[author] ??= []).add((place: onBoard(place), at: _now()));
    _see(author, onBoard(place));
    _live.tell();
  }

  void _see(String author, Offset place) {
    if (author != me) _seen[author] = (place: place, at: _now());
  }

  /// Forgets what has faded. Answers whether anything is left.
  bool dropOld() {
    final oldest = _now().subtract(pointerFade);
    _trails.removeWhere((_, trail) {
      trail.removeWhere((pointed) => !pointed.at.isAfter(oldest));
      return trail.isEmpty;
    });
    final before = _now().subtract(nameStays);
    _seen.removeWhere((_, seen) => !seen.at.isAfter(before));
    if (_denied case final denied? when !denied.at.at.isAfter(before)) {
      _denied = null;
    }
    return _trails.isNotEmpty || _seen.isNotEmpty || _denied != null;
  }

  /// How much a place still shows, from 0 to 1.
  double strengthOf(PointedAt pointed) =>
      (1 -
              _now().difference(pointed.at).inMicroseconds /
                  pointerFade.inMicroseconds)
          .clamp(0, 1)
          .toDouble();

  /// Someone left the board.
  void forget(String author) {
    _drafts.remove(author);
    _trails.remove(author);
    _seen.remove(author);
    _live.tell();
  }

  void _changed() {
    _shown = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }
}

/// What the person did in one go.
typedef _Step = ({List<BoardShape> added, List<BoardShape> removed});

/// As much of [words] as fits into one text on the board.
String cutWords(String words) => words.length <= maxTextCharacters
    ? words
    : words.characters.takeWhile(_fits(maxTextCharacters)).string;

/// Keeps whole characters while they fit into [most] units of text.
bool Function(String) _fits(int most) {
  var length = 0;
  return (character) => (length += character.length) <= most;
}

class _News extends ChangeNotifier {
  void tell() => notifyListeners();
}
