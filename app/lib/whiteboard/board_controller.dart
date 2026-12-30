import 'package:flutter/widgets.dart';

import '../random_id.dart';
import 'board.dart';

enum BoardTool { pen, line, arrow, rectangle, ellipse, text, eraser, pointer }

/// Where someone points, and since when.
typedef PointedAt = ({Offset place, DateTime at});

/// How long a place that someone pointed at stays visible.
const pointerFade = Duration(milliseconds: 1200);

/// Holds one board: what the server has confirmed, and on top of that what this person drew
/// a moment ago.
class BoardController extends ChangeNotifier {
  /// [send] passes a change on to the server, which answers with [receive] or [refuse].
  BoardController({
    required this.me,
    required this.send,
    Iterable<BoardShape> shapes = const [],
    this._mayDraw = true,
    this.mayClear = false,
    DateTime Function()? now,
  }) : _board = Board(shapes),
       _now = now ?? DateTime.now;

  /// The account of this person.
  final String me;
  final void Function(BoardChange change) send;
  final DateTime Function() _now;

  /// Whether this person may clear what others drew.
  final bool mayClear;

  bool _mayDraw;
  bool get mayDraw => _mayDraw;
  set mayDraw(bool may) {
    if (may == _mayDraw) return;
    if (!may) cancel();
    _mayDraw = may;
    notifyListeners();
  }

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
  Iterable<BoardShape> get shapes => _erased.isEmpty
      ? _all.shapes
      : _all.shapes.where((shape) => !_erased.containsKey(shape.id));

  bool get isFull => _all.isFull;

  /// Tells about [drafts] and [trails], which change many times a second.
  Listenable get live => _live;
  final _live = _News();

  final _drafts = <String, BoardShape>{};
  final _trails = <String, List<PointedAt>>{};

  /// What people are drawing right now, by their account.
  Map<String, BoardShape> get drafts => _drafts;

  /// Where people point, by their account, the oldest place first.
  Map<String, List<PointedAt>> get trails => _trails;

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

  bool get canUndo => mayDraw && _done.isNotEmpty;
  bool get canRedo => mayDraw && _undone.isNotEmpty;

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
    if (add.isNotEmpty) _make(AddShapes(randomId(), add));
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
    if (!mayDraw || tool == BoardTool.text) return;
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

  void move(Offset place) {
    if (!_isDown) return;
    final to = onBoard(place), last = _last!;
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
      case BoardTool.text:
        break;
    }
    _last = to;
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

  void write(Offset place, String words) {
    final text = words.trim();
    if (!mayDraw || isFull || text.isEmpty) return;
    final shape = BoardText(
      id: randomId(),
      author: me,
      colour: colour,
      width: width,
      place: onBoard(place),
      words: text.length > maxTextCharacters
          ? text.characters.takeWhile(_fits(maxTextCharacters)).string
          : text,
    );
    _remember((added: [shape], removed: const []));
    _make(AddShapes(randomId(), [shape]));
  }

  void clear() {
    if (!mayClear) return;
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

  /// Wipes along a line, so that a quick move misses nothing. It touches only what this
  /// person drew.
  void _erase(Offset from, Offset to) {
    final steps = ((to - from).distance / eraserRadius).ceil().clamp(1, 1000);
    final before = _erased.length;
    for (final shape in _all.shapes) {
      if (shape.author != me || _erased.containsKey(shape.id)) continue;
      for (var i = 0; i <= steps; i++) {
        final place = Offset.lerp(from, to, i / steps)!;
        if (!shape.isTouchedBy(place, eraserRadius)) continue;
        _erased[shape.id] = shape;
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
    final before = _pending.length;
    _pending.removeWhere((own) => own.id == change.id);
    final isOwn = _pending.length != before;
    _board.apply(change);
    if (change is ClearBoard && !isOwn) _forgetSteps();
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
    _board = Board(shapes);
    _drafts.removeWhere((author, _) => author != me);
    _live.tell();
    _changed();
  }

  /// Someone else is drawing [shape], or stopped without finishing it.
  void showDraft(String author, BoardShape? shape) {
    if (author == me) return;
    shape == null ? _drafts.remove(author) : _drafts[author] = shape;
    _live.tell();
  }

  /// Someone points at [place].
  void point(String author, Offset place) {
    final now = _now();
    dropOldTrails();
    (_trails[author] ??= []).add((place: onBoard(place), at: now));
    _live.tell();
  }

  /// Forgets places that have faded. Answers whether any are left.
  bool dropOldTrails() {
    final oldest = _now().subtract(pointerFade);
    _trails.removeWhere((_, trail) {
      trail.removeWhere((pointed) => !pointed.at.isAfter(oldest));
      return trail.isEmpty;
    });
    return _trails.isNotEmpty;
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

/// Keeps whole characters while they fit into [most] units of text.
bool Function(String) _fits(int most) {
  var length = 0;
  return (character) => (length += character.length) <= most;
}

class _News extends ChangeNotifier {
  void tell() => notifyListeners();
}
