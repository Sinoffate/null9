import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import 'board.dart';
import 'board_controller.dart';

/// What the server says about a board, apart from what is drawn on it.
@immutable
class BoardDetails {
  const BoardDetails({
    required this.id,
    required this.channelId,
    required this.name,
    required this.openedBy,
    required this.hasGrid,
    required this.isKept,
    required this.isOpen,
    required this.background,
  });

  BoardDetails.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      name = json['name'] as String,
      openedBy = json['opened_by'] as String?,
      hasGrid = json['grid'] as bool,
      isKept = json['kept'] as bool,
      isOpen = json['is_open'] as bool,
      background = json['background'] as String?;

  final String id;
  final String channelId;
  final String name;

  /// Null once that person has deleted their account.
  final String? openedBy;
  final bool hasGrid;
  final bool isKept;
  final bool isOpen;

  /// The file that lies under it.
  final String? background;
}

/// Why the server did not take a change.
enum BoardRefusal { tooMuch, full, notAllowed, gone, invalid }

/// Keeps a board the same as on the server, and opens the connection again when it is lost.
/// See "Whiteboards" in `docs/server-api.md`.
class BoardConnection {
  BoardConnection({
    required String me,
    required this.connect,
    required this.onClosed,
    required this.onSignedOut,
    required this.onRefused,
    bool mayDraw = true,
    bool mayClear = false,
  }) {
    board = BoardController(
      me: me,
      send: _sendChange,
      mayDraw: mayDraw,
      mayClear: mayClear,
    )..isConnected = false;
    board.live.addListener(_sendSoon);
  }

  final Future<LiveSocket> Function() connect;

  /// The board was closed, or this person can't see it any more.
  final void Function() onClosed;
  final void Function() onSignedOut;
  final void Function(BoardRefusal refusal) onRefused;

  late final BoardController board;

  /// Null until the server has sent the board for the first time.
  final ValueNotifier<BoardDetails?> details = ValueNotifier(null);

  /// How often others see what this person is drawing.
  static const draftEvery = Duration(milliseconds: 50);
  static const _longestWait = 15;

  /// More than the largest board takes in one message.
  static const _mostText = 1024 * 1024;

  final _random = Random();
  LiveSocket? _socket;
  Timer? _retry;
  int _failures = 0;

  /// Changes with every attempt, so that an old one can tell it was replaced.
  int _attempt = 0;

  /// What has arrived of the whole board. Null when nothing is on its way.
  Board? _arriving;

  void start() => unawaited(_run(++_attempt));

  void dispose() {
    _stop();
    board.live.removeListener(_sendSoon);
    board.dispose();
    details.dispose();
  }

  void _stop() {
    _attempt++;
    _retry?.cancel();
    _draftTimer?.cancel();
    _draftTimer = null;
    _socket?.close();
    _socket = null;
    board.isConnected = false;
  }

  Future<void> _run(int attempt) async {
    var isBroken = false;
    try {
      final socket = await connect();
      if (attempt != _attempt) return socket.close();
      _socket = socket;
      await for (final text in socket.messages) {
        if (attempt != _attempt) return;
        if (isBroken) continue;
        try {
          if (text.length > _mostText) throw const FormatException('Too long');
          _hear(jsonDecode(text) as Json);
        } on Object {
          // The board may not be the same as that of others any more.
          isBroken = true;
          _socket = null;
          board.isConnected = false;
          socket.close();
        }
      }
      if (attempt != _attempt) return;
      if (socket.closeCode == LiveUpdates.sessionEnded ||
          socket.closeCode == LiveUpdates.accountDeleted) {
        _stop();
        return onSignedOut();
      }
    } on ApiException catch (error) {
      if (attempt != _attempt) return;
      switch (error.problem) {
        case ApiProblem.signedOut:
          _stop();
          return onSignedOut();
        case ApiProblem.notFound:
          return _end();
        case _:
          break;
      }
    } on IOException {
      if (attempt != _attempt) return;
    }
    _socket = null;
    _arriving = null;
    _said = null;
    board.isConnected = false;
    final seconds = min(_longestWait, 1 << min(_failures++, 5));
    // Spread out, so that a restarted server is not asked by everyone at once.
    _retry = Timer(
      Duration(milliseconds: seconds * 1000 - _random.nextInt(seconds * 250)),
      start,
    );
  }

  void _end() {
    _stop();
    onClosed();
  }

  void _hear(Json json) {
    String user() => json['user_id'] as String;
    String id() => json['id'] as String;
    switch (json['type']) {
      case 'reset':
        details.value = BoardDetails.fromJson(json['board'] as Json);
        _arriving = Board();
      case 'shapes':
        _arriving!.apply(AddShapes('', _shapes(json)));
        if (_arriving!.isTooLarge) throw const FormatException('Too much');
      case 'ready':
        _failures = 0;
        board
          ..reset(_arriving!.shapes)
          ..isConnected = true;
        _arriving = null;
        // The server knows which of these it has done already.
        board.pending.forEach(_sendChange);
      case 'details':
        details.value = BoardDetails.fromJson(json['board'] as Json);
      case 'added':
        board.receive(AddShapes(id(), _shapes(json)));
        if (board.isTooLarge) throw const FormatException('Too much');
      case 'restored':
        board.receive(RestoreShapes(id(), _shapes(json)));
        if (board.isTooLarge) throw const FormatException('Too much');
      case 'removed':
        final ids = (json['shape_ids'] as List).cast<String>().toList();
        board.receive(RemoveShapes(id(), ids));
      case 'cleared':
        board.receive(ClearBoard(id()));
      case 'taken':
        // The board that arrived shows it already.
        board.refuse(id());
      case 'refused':
        board.refuse(id());
        onRefused(switch (json['reason']) {
          'too_much' => BoardRefusal.tooMuch,
          'full' => BoardRefusal.full,
          'not_allowed' => BoardRefusal.notAllowed,
          'gone' => BoardRefusal.gone,
          _ => BoardRefusal.invalid,
        });
      case 'draft':
        _showDraft(user(), json);
      case 'pointer':
        final (x, y) = (json['x'] as int, json['y'] as int);
        board.point(user(), Offset(x.toDouble(), y.toDouble()));
      case 'left':
        board.forget(user());
      case 'closed':
        _end();
    }
  }

  static List<BoardShape> _shapes(Json json) => [
    for (final shape in json['shapes'] as List) ?shapeFromJson(shape as Json),
  ];

  void _showDraft(String author, Json json) {
    final shape = switch (json['shape']) {
      final Json shape => shapeFromJson(shape),
      _ => null,
    };
    final from = json['from'] as int;
    if (shape is! BoardStroke || from == 0) {
      return board.showDraft(author, shape);
    }
    // Only what is new. Without the points before that, the finished line has to do.
    final before = board.drafts[author];
    if (before is! BoardStroke ||
        before.id != shape.id ||
        before.points.length < from) {
      return;
    }
    if (from + shape.points.length > maxStrokePoints) {
      throw const FormatException('Too long');
    }
    board.showDraft(
      author,
      BoardStroke(
        id: shape.id,
        author: author,
        colour: shape.colour,
        width: shape.width,
        points: [...before.points.take(from), ...shape.points],
      ),
    );
  }

  void _send(Json message) => _socket?.send(jsonEncode(message));

  void _sendChange(BoardChange change) => _send({
    'id': change.id,
    ...switch (change) {
      AddShapes(:final shapes) => {
        'type': 'add',
        'shapes': shapes.map(shapeToJson).toList(),
      },
      RestoreShapes(:final shapes) => {
        'type': 'restore',
        'shape_ids': [for (final shape in shapes) shape.id],
      },
      RemoveShapes(:final shapeIds) => {
        'type': 'remove',
        'shape_ids': shapeIds,
      },
      ClearBoard() => {'type': 'clear'},
    },
  });

  // What this person is drawing, which nobody stores.

  Timer? _draftTimer;

  /// The draft that others were last told about, or null if there is none.
  BoardShape? _said;
  PointedAt? _pointed;

  void _sendSoon() {
    if (!board.isConnected) return;
    _draftTimer ??= Timer(draftEvery, () {
      _draftTimer = null;
      _sendDraft();
      _sendPointer();
    });
  }

  void _sendDraft() {
    final (before, now) = (_said, board.drafts[board.me]);
    if (identical(before, now)) return;
    _said = now;
    if (now == null) {
      // Others take it away by themselves when the finished one arrives.
      final isFinished =
          board.shapes.any((shape) => shape.id == before!.id) ||
          board.pending.any(
            (change) =>
                change is AddShapes &&
                change.shapes.any((shape) => shape.id == before!.id),
          );
      if (!isFinished) _send({'type': 'draft', 'shape': null});
      return;
    }
    final json = shapeToJson(now);
    var from = 0;
    if (now is BoardStroke && before is BoardStroke && now.id == before.id) {
      from = before.points.length;
      json['points'] = (json['points']! as List).sublist(from * 2);
    }
    _send({'type': 'draft', 'shape': json, 'from': from});
  }

  void _sendPointer() {
    final now = board.trails[board.me]?.lastOrNull;
    if (now == null || now == _pointed) return;
    _pointed = now;
    _send({
      'type': 'pointer',
      'x': now.place.dx.round(),
      'y': now.place.dy.round(),
    });
  }
}

Json shapeToJson(BoardShape shape) {
  final (kind, places) = switch (shape) {
    BoardStroke(:final points) => ('stroke', points),
    BoardFigure(:final kind, :final from, :final to) => (kind.name, [from, to]),
    BoardText(:final start) => ('text', [start]),
  };
  return {
    'id': shape.id,
    'kind': kind,
    'color': shape.colour.name,
    'width': shape.width.name,
    'points': [
      for (final place in places) ...[place.dx.round(), place.dy.round()],
    ],
    if (shape is BoardText) 'words': shape.words,
  };
}

/// Null for something that this version of the app does not know. Throws for something that no
/// board can hold, because the server is not trusted to have checked it.
BoardShape? shapeFromJson(Json json) {
  final colour = BoardColour.values.asNameMap()[json['color']];
  final width = BoardWidth.values.asNameMap()[json['width']];
  if (colour == null || width == null) return null;
  final id = json['id'] as String;
  final author = json['user_id'] as String;
  final numbers = (json['points'] as List).cast<int>();
  if (numbers.isEmpty ||
      numbers.length.isOdd ||
      numbers.length > maxStrokePoints * 2) {
    throw const FormatException('Not a line');
  }
  final points = [
    for (var i = 0; i < numbers.length; i += 2)
      Offset(numbers[i].toDouble(), numbers[i + 1].toDouble()),
  ];
  if (points.any((place) => onBoard(place) != place)) {
    throw const FormatException('Off the board');
  }
  switch (json['kind']) {
    case 'stroke':
      return BoardStroke(
        id: id,
        author: author,
        colour: colour,
        width: width,
        points: points,
      );
    case 'text':
      final words = json['words'] as String;
      if (words.length > maxTextCharacters) {
        throw const FormatException('Too many words');
      }
      return BoardText(
        id: id,
        author: author,
        colour: colour,
        width: width,
        start: points.single,
        words: words,
      );
    case final kind:
      final figure = BoardFigureKind.values.asNameMap()[kind];
      if (figure == null) return null;
      final [from, to] = points;
      return BoardFigure(
        id: id,
        author: author,
        colour: colour,
        width: width,
        kind: figure,
        from: from,
        to: to,
      );
  }
}
