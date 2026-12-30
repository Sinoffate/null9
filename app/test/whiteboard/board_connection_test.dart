import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_connection.dart';
import 'package:null9/whiteboard/board_controller.dart';

import '../fake_live.dart';
import 'board_parts.dart';

const _details = {
  'id': 'b',
  'channel_id': 'c',
  'name': 'Raid plan',
  'opened_by': 'jo',
  'grid': true,
  'kept': false,
  'is_open': true,
  'background': null,
  'created_at': '2026-12-30T12:00:00Z',
};

Map<String, Object?> _dot(String id, String author) => {
  'id': id,
  'user_id': author,
  'kind': 'stroke',
  'color': 'red',
  'width': 'thick',
  'points': [10, 20],
};

void main() {
  late FakeLive server;
  late BoardConnection connection;
  late List<String> heard;

  setUp(() {
    server = FakeLive();
    heard = [];
    connection = BoardConnection(
      me: 'jo',
      connect: server.connect,
      onClosed: () => heard.add('closed'),
      onSignedOut: () => heard.add('signed out'),
      onRefused: (refusal) => heard.add(refusal.name),
    );
  });

  /// Closes the connection within the test, because its timers belong to that.
  void check(String what, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(what, (tester) async {
        await body(tester);
        connection.dispose();
      });

  List<Object?> sent(String type) => [
    for (final message in server.socket.sent)
      if ((message! as Map)['type'] == type) message,
  ];

  void sendAll(List<Map<String, Object?>> shapes) {
    server.push({'type': 'reset', 'board': _details});
    if (shapes.isNotEmpty) server.push({'type': 'shapes', 'shapes': shapes});
    server.push({'type': 'ready'});
  }

  Future<void> open(
    WidgetTester tester, [
    List<Map<String, Object?>> shapes = const [],
  ]) async {
    connection.start();
    await tester.pump();
    sendAll(shapes);
    await tester.pump();
  }

  BoardController board() => connection.board;

  check('shows the whole board once all of it is there', (tester) async {
    connection.start();
    await tester.pump();
    expect(board().canDraw, isFalse);
    server
      ..push({'type': 'reset', 'board': _details})
      ..push({
        'type': 'shapes',
        'shapes': [_dot('1', 'jo')],
      });
    await tester.pump();
    expect(board().shapes, isEmpty);
    server
      ..push({
        'type': 'shapes',
        'shapes': [_dot('2', 'mako')],
      })
      ..push({'type': 'ready'});
    await tester.pump();
    expect(board().canDraw, isTrue);
    expect([for (final shape in board().shapes) shape.id], ['1', '2']);
    final shape = board().shapes.last as BoardStroke;
    expect(shape.author, 'mako');
    expect((shape.colour, shape.width), (BoardColour.red, BoardWidth.thick));
    expect(shape.points, const [Offset(10, 20)]);
    final details = connection.details.value!;
    expect((details.name, details.hasGrid), ('Raid plan', true));
    server.push({
      'type': 'details',
      'board': {..._details, 'name': 'Boss', 'kept': true, 'background': 'f'},
    });
    await tester.pump();
    final now = connection.details.value!;
    expect((now.name, now.isKept, now.background), ('Boss', true, 'f'));
  });

  check('every kind of shape comes back as it went', (tester) async {
    await open(tester);
    final shapes = [
      BoardStroke(
        id: '1',
        author: 'jo',
        colour: BoardColour.white,
        width: BoardWidth.thin,
        points: const [Offset(1, 2), Offset(3, 4)],
      ),
      for (final kind in BoardFigureKind.values)
        BoardFigure(
          id: kind.name,
          author: 'jo',
          colour: BoardColour.purple,
          width: BoardWidth.medium,
          kind: kind,
          from: const Offset(1, 2),
          to: const Offset(16000, 9000),
        ),
      BoardText(
        id: 't',
        author: 'jo',
        colour: BoardColour.green,
        width: BoardWidth.thick,
        start: const Offset(5, 6),
        words: 'Meet here',
      ),
    ];
    for (final shape in shapes) {
      final json = shapeToJson(shape);
      final back = shapeFromJson({...json, 'user_id': 'jo'})!;
      expect(shapeToJson(back), json);
      expect(back.runtimeType, shape.runtimeType);
      expect(back.author, 'jo');
    }
    expect(shapeToJson(shapes.last), {
      'id': 't',
      'kind': 'text',
      'color': 'green',
      'width': 'thick',
      'points': [5, 6],
      'words': 'Meet here',
    });
    // From a newer server.
    expect(shapeFromJson({..._dot('1', 'jo'), 'kind': 'cube'}), isNull);
    expect(shapeFromJson({..._dot('1', 'jo'), 'color': 'pink'}), isNull);
  });

  check('sends changes and takes what others do', (tester) async {
    await open(tester, [_dot('1', 'mako')]);
    board().drag(Offset.zero, const Offset(100, 0));
    final add = sent('add').single! as Map;
    final own = (add['shapes'] as List).single as Map;
    expect(own['points'], [0, 0, 100, 0]);
    expect(own.containsKey('user_id'), isFalse);
    expect(board().pending, hasLength(1));
    server
      ..push({
        'type': 'added',
        'id': 'x',
        'user_id': 'mako',
        'shapes': [_dot('2', 'mako')],
      })
      ..push({
        'type': 'added',
        'id': add['id'],
        'user_id': 'jo',
        'shapes': [
          {...own, 'user_id': 'jo'},
        ],
      });
    await tester.pump();
    expect(board().pending, isEmpty);
    expect([for (final s in board().shapes) s.id], ['1', '2', own['id']]);

    board().undo();
    final remove = sent('remove').single! as Map;
    expect(remove['shape_ids'], [own['id']]);
    server.push({...remove, 'type': 'removed', 'user_id': 'jo'});
    await tester.pump();
    board().redo();
    expect((sent('restore').single! as Map)['shape_ids'], [own['id']]);
    server
      ..push({
        'type': 'removed',
        'id': 'y',
        'user_id': 'mako',
        'shape_ids': ['1'],
      })
      ..push({
        'type': 'restored',
        'id': 'z',
        'user_id': 'mako',
        'shapes': [_dot('1', 'mako')],
      });
    await tester.pump();
    expect([for (final s in board().shapes) s.id], ['2', '1', own['id']]);
    server.push({'type': 'cleared', 'id': 'w', 'user_id': 'mako'});
    await tester.pump();
    expect([for (final s in board().shapes) s.id], [own['id']]);
  });

  check('sends what has no answer again after a cut', (tester) async {
    await open(tester);
    board().drag(Offset.zero, const Offset(100, 0));
    board().drag(Offset.zero, const Offset(200, 0));
    final before = sent('add');
    server.drop(1012);
    await tester.pump();
    expect(board().canDraw, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(server.sockets, hasLength(2));
    expect(server.socket.sent, isEmpty, reason: 'the board is not there yet');
    // The server had taken the first one.
    final first = ((before.first! as Map)['shapes'] as List).single as Map;
    sendAll([
      {...first, 'user_id': 'jo'},
    ]);
    await tester.pump();
    expect(sent('add'), before);
    server.push({'type': 'taken', 'id': (before.first! as Map)['id']});
    await tester.pump();
    expect(board().pending, hasLength(1));
    expect(board().shapes, hasLength(2));
  });

  check('says why something was refused', (tester) async {
    await open(tester);
    board().drag(Offset.zero, const Offset(100, 0));
    final id = (sent('add').single! as Map)['id'];
    server.push({'type': 'refused', 'id': id, 'reason': 'too_much'});
    await tester.pump();
    expect(board().shapes, isEmpty);
    expect(heard, ['tooMuch']);
    server.push({'type': 'refused', 'id': 'x', 'reason': 'something new'});
    await tester.pump();
    expect(heard, ['tooMuch', 'invalid']);
  });

  check('sends only new points while someone draws', (tester) async {
    await open(tester);
    final step = BoardConnection.draftEvery;
    board()
      ..begin(Offset.zero)
      ..move(const Offset(100, 0))
      ..move(const Offset(200, 0));
    await tester.pump(step);
    board().move(const Offset(300, 0));
    await tester.pump(step);
    // Nothing new, so nothing to say.
    await tester.pump(step * 5);
    final drafts = sent('draft').cast<Map<String, Object?>>();
    expect([for (final draft in drafts) draft['from']], [0, 3]);
    expect(
      [for (final draft in drafts) (draft['shape']! as Map)['points']],
      [
        [0, 0, 100, 0, 200, 0],
        [300, 0],
      ],
    );
    // The finished one says it all.
    board().end();
    await tester.pump(step * 5);
    expect(sent('draft'), hasLength(2));

    // One that is taken back has to go away for the others.
    board()
      ..begin(Offset.zero)
      ..move(const Offset(100, 0));
    await tester.pump(step);
    board().cancel();
    await tester.pump(step);
    expect((sent('draft').last! as Map)['shape'], isNull);
    expect(sent('draft'), hasLength(4));

    board()
      ..tool = BoardTool.pointer
      ..begin(const Offset(5, 6));
    await tester.pump(step);
    expect(sent('pointer'), [
      {'type': 'pointer', 'x': 5, 'y': 6},
    ]);
    board().end();
    await tester.pump(step * 5);
    expect(sent('pointer'), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
  });

  check('shows what others are drawing', (tester) async {
    await open(tester);
    Map<String, Object?> draft(List<int> points, int from) => {
      'type': 'draft',
      'user_id': 'mako',
      'shape': {..._dot('1', 'mako'), 'points': points},
      'from': from,
    };
    // Someone who came in the middle can't show the rest of a line.
    server.push(draft([9, 9], 5));
    await tester.pump();
    expect(board().drafts, isEmpty);
    server
      ..push(draft([1, 1, 2, 2], 0))
      ..push(draft([3, 3], 2));
    await tester.pump();
    expect((board().drafts['mako']! as BoardStroke).points, const [
      Offset(1, 1),
      Offset(2, 2),
      Offset(3, 3),
    ]);
    server.push({'type': 'draft', 'user_id': 'mako', 'shape': null, 'from': 0});
    await tester.pump();
    expect(board().drafts, isEmpty);
    server
      ..push({'type': 'pointer', 'user_id': 'mako', 'x': 7, 'y': 8})
      ..push(draft([1, 1], 0));
    await tester.pump();
    expect(board().trails['mako']!.single.place, const Offset(7, 8));
    server.push({'type': 'left', 'user_id': 'mako'});
    await tester.pump();
    expect(board().trails, isEmpty);
    expect(board().drafts, isEmpty);
  });

  check('ends when the board closes', (tester) async {
    await open(tester, [_dot('1', 'mako')]);
    server.push({'type': 'closed'});
    await tester.pump();
    server.drop(1000);
    await tester.pump(const Duration(minutes: 2));
    expect(heard, ['closed']);
    expect(server.sockets, hasLength(1));
    expect(board().canDraw, isFalse);
  });

  check('ends when it can not be opened, or the session is over', (
    tester,
  ) async {
    server.failure = const ApiException(ApiProblem.notFound, 'Gone.');
    connection.start();
    await tester.pump(const Duration(minutes: 2));
    expect(server.attempts, 1);
    expect(heard, ['closed']);

    final other = FakeLive();
    final second = BoardConnection(
      me: 'jo',
      connect: other.connect,
      onClosed: () => heard.add('closed'),
      onSignedOut: () => heard.add('signed out'),
      onRefused: (_) {},
    )..start();
    await tester.pump();
    other.drop(4001);
    await tester.pump(const Duration(minutes: 2));
    expect(other.attempts, 1);
    expect(heard, ['closed', 'signed out']);
    second.dispose();
  });

  check('puts together what comes back in parts', (tester) async {
    await open(tester, [_dot('0', 'mako'), _dot('1', 'jo'), _dot('2', 'jo')]);
    board()
      ..tool = BoardTool.eraser
      ..begin(const Offset(10, 20))
      ..end();
    final gone = sent('remove').single! as Map;
    final ids = gone['shape_ids'] as List;
    expect(ids, ['1', '2']);
    server.push({
      'type': 'removed',
      'id': gone['id'],
      'user_id': 'jo',
      'shape_ids': ids,
    });
    await tester.pump();
    board().undo();
    final back = (sent('restore').single! as Map)['id'];
    for (final id in ids) {
      server.push({
        'type': 'restored',
        'id': back,
        'user_id': 'jo',
        'shapes': [_dot('$id', 'jo')],
      });
      await tester.pump();
      expect([for (final shape in board().shapes) shape.id], ['0', '1', '2']);
    }
    expect(board().pending, isEmpty);
  });

  check('treats something unreadable as a lost connection', (tester) async {
    await open(tester);
    board()
      ..begin(Offset.zero)
      ..move(const Offset(100, 0));
    server.push({'type': 'added'});
    await tester.pump();
    // Nobody can draw something that would be lost.
    expect(board().canDraw, isFalse);
    expect(sent('draft'), isEmpty);
    await tester.pump(const Duration(seconds: 2));
    expect(server.sockets.first.isClosed, isTrue);
    expect(server.sockets, hasLength(2));
    // What a newer server says is no reason for that.
    sendAll([]);
    server.push({'type': 'fireworks'});
    await tester.pump(const Duration(seconds: 2));
    expect(server.sockets, hasLength(2));
  });

  group('takes nothing from a server that no board can hold:', () {
    Map<String, Object?> dot(List<int> points, {String id = '1'}) => {
      ..._dot(id, 'mako'),
      'points': points,
    };
    List<int> line(int points) => [
      for (var i = 0; i < points; i++) ...[i, i],
    ];
    Map<String, Object?> added(Map<String, Object?> shape) => {
      'type': 'added',
      'id': 'c',
      'shapes': [shape],
    };
    Map<String, Object?> draft(int from, List<int> points) => {
      'type': 'draft',
      'user_id': 'mako',
      'from': from,
      'shape': dot(points),
    };

    void refuses(String what, List<Map<String, Object?>> messages) =>
        check(what, (tester) async {
          await open(tester);
          for (final message in messages.take(messages.length - 1)) {
            server.push(message);
          }
          await tester.pump();
          expect(board().canDraw, isTrue);
          server.push(messages.last);
          await tester.pump();
          expect(board().canDraw, isFalse);
          expect(tester.takeException(), isNull);
        });

    refuses('a line without points', [added(dot([]))]);
    refuses('half a place', [
      added(dot([1, 2, 3])),
    ]);
    refuses('a place off the board', [
      added(dot([16001, 0])),
    ]);
    refuses('a place above the board', [
      added(dot([0, -1])),
    ]);
    refuses('a line that is too long', [
      added(dot(line(1000))),
      added(dot(line(1001), id: '2')),
    ]);
    refuses('too many words', [
      added({
        ...dot([0, 0]),
        'kind': 'text',
        'words': 'a' * 201,
      }),
    ]);
    refuses('a draft without points', [draft(0, [])]);
    refuses('a draft that grows too long', [
      draft(0, line(900)),
      draft(900, line(100)),
      draft(1000, line(1)),
    ]);
    refuses('more points than a board has room for', [
      for (var i = 0; i <= 100; i++) added(dot(line(1000), id: '$i')),
    ]);
    refuses('more shapes than a board has room for', [
      for (var i = 0; i <= 3000; i++) added(dot([0, 0], id: '$i')),
    ]);
    refuses('a whole board that is too large', [
      {'type': 'reset', 'board': _details},
      {
        'type': 'shapes',
        'shapes': [
          for (var i = 0; i <= 3000; i++) dot([0, 0], id: '$i'),
        ],
      },
    ]);
  });
}
