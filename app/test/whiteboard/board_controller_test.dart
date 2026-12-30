import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_controller.dart';

import 'board_parts.dart';

void main() {
  group('Drawing', () {
    test('a stroke is sent once it is finished', () {
      final sent = <BoardChange>[];
      final board = BoardController(me: 'jo', send: sent.add);
      board
        ..begin(const Offset(100, 100))
        ..move(const Offset(200, 100))
        ..move(const Offset(300.4, 180.6));
      expect(sent, isEmpty);
      expect(board.drafts.keys, ['jo']);

      board.end();
      final stroke = board.shapes.single as BoardStroke;
      expect(stroke.points, const [
        Offset(100, 100),
        Offset(200, 100),
        Offset(300, 181),
      ]);
      expect(stroke.author, 'jo');
      expect(sent.single, isA<AddShapes>());
      expect(board.drafts, isEmpty);
    });

    test('a single touch of the pen leaves a dot', () {
      final board = alone()
        ..begin(const Offset(100, 100))
        ..end();
      expect((board.shapes.single as BoardStroke).points, hasLength(1));
    });

    test('a click with a shape leaves nothing', () {
      final board = alone()
        ..tool = BoardTool.rectangle
        ..begin(const Offset(100, 100))
        ..end();
      expect(board.shapes, isEmpty);
      expect(board.canUndo, isFalse);
    });

    test('nothing ends up outside the board', () {
      final board = alone()
        ..drag(const Offset(-50, 40), const Offset(99999, 9));
      expect((board.shapes.single as BoardStroke).points, const [
        Offset(0, 40),
        Offset(16000, 9),
      ]);
    });

    test('a long stroke becomes several shapes, and one step to undo', () {
      final board = alone()..begin(Offset.zero);
      for (var i = 1; i <= maxStrokePoints * 2 + 10; i++) {
        board.move(Offset(i % 2 * 100, i * 4));
      }
      board.end();
      final strokes = board.shapes.cast<BoardStroke>().toList();
      expect(strokes, hasLength(3));
      for (final stroke in strokes) {
        expect(stroke.points.length, lessThanOrEqualTo(maxStrokePoints));
      }
      expect(strokes[1].points.first, strokes[0].points.last);
      expect({for (final stroke in strokes) stroke.id}, hasLength(3));
      board.undo();
      expect(board.shapes, isEmpty);
      board.redo();
      expect(board.shapes, hasLength(3));
    });

    test('a second finger takes back the stroke, also a long one', () {
      final board = alone()..begin(Offset.zero);
      for (var i = 1; i <= maxStrokePoints + 10; i++) {
        board.move(Offset(i % 2 * 100, i * 4));
      }
      board.cancel();
      expect(board.shapes, isEmpty);
      expect(board.drafts, isEmpty);
      expect(board.canUndo, isFalse);
    });

    test('words are cut between whole characters', () {
      final board = alone()..write(Offset.zero, '  ${'👩‍🚀' * 100}  ');
      final words = (board.shapes.single as BoardText).words;
      expect(words, '👩‍🚀' * 40);
      board.write(Offset.zero, '  \n ');
      expect(board.shapes, hasLength(1));
    });

    test('words fit on the board wherever they start', () {
      for (final place in const [Offset(100, 8700), Offset(16000, 9000)]) {
        for (final words in ['hello there', 'wide words ' * 18]) {
          final board = alone()
            ..width = BoardWidth.thick
            ..write(place, words);
          final text = board.shapes.single as BoardText;
          expect(text.place.dy, greaterThanOrEqualTo(0));
          // The eraser touches it only where letters are.
          expect(text.isTouchedBy(const Offset(8000, 9010), 0), isFalse);
          expect(text.isTouchedBy(Offset(text.place.dx, 9010), 0), isFalse);
          expect(text.isTouchedBy(text.place, 0), isTrue);
        }
      }
    });

    test('someone without the permission can draw nothing', () {
      final board = BoardController(
        me: 'jo',
        send: (_) => fail('Nothing to send'),
        mayDraw: false,
      );
      board
        ..drag(Offset.zero, const Offset(900, 900))
        ..write(Offset.zero, 'Hello')
        ..clear();
      expect(board.shapes, isEmpty);
    });

    test('nobody draws while the connection is lost', () {
      final board = alone()..begin(Offset.zero);
      board.isConnected = false;
      board
        ..end()
        ..drag(Offset.zero, const Offset(900, 900));
      expect(board.shapes, isEmpty);
      board
        ..isConnected = true
        ..drag(Offset.zero, const Offset(900, 900));
      expect(board.shapes, hasLength(1));
    });

    test('Shift keeps lines straight and shapes even', () {
      final board = alone()
        ..tool = BoardTool.line
        ..begin(const Offset(1000, 1000))
        ..move(const Offset(3000, 1100), isEven: true)
        ..end();
      expect((board.shapes.single as BoardFigure).to.dy, 1000);
      board
        ..tool = BoardTool.rectangle
        ..begin(const Offset(5000, 5000))
        ..move(const Offset(4000, 5300), isEven: true)
        ..end();
      final box = board.shapes.last as BoardFigure;
      expect(box.to, const Offset(4000, 6000));
    });

    test('changed words take the place of the old ones, in one step', () {
      final room = Room(['jo', 'sam']);
      final [jo, sam] = room.people;
      jo.write(const Offset(1000, 1000), 'Base');
      room.deliverAll();
      expect(sam.ownTextAt(const Offset(1100, 1200)), isNull);
      final old = jo.ownTextAt(const Offset(1100, 1200))!;
      jo.write(Offset.zero, 'Our base', old: old);
      room.deliverAll();
      final now = sam.shapes.single as BoardText;
      expect((now.words, now.place), ('Our base', old.place));
      jo.undo();
      room.deliverAll();
      expect((sam.shapes.single as BoardText).words, 'Base');
      jo.write(Offset.zero, '', old: old);
      room.deliverAll();
      expect(sam.shapes, isEmpty);
    });

    test('losing the permission ends a stroke', () {
      final board = alone()..begin(Offset.zero);
      board.mayDraw = false;
      board
        ..move(const Offset(900, 900))
        ..end();
      expect(board.shapes, isEmpty);
      expect(board.drafts, isEmpty);
    });

    test('a full board takes nothing new, but can be erased', () {
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [for (var i = 0; i < maxShapes; i++) dot('jo', '$i', i * 5)],
      );
      expect(board.isFull, isTrue);
      board
        ..drag(Offset.zero, const Offset(900, 900))
        ..write(Offset.zero, 'Hello');
      expect(board.shapes, hasLength(maxShapes));
      board
        ..tool = BoardTool.eraser
        ..drag(Offset.zero, const Offset(900, 0));
      expect(board.isFull, isFalse);
    });

    test('a board is full by points too', () {
      final points = List.filled(maxStrokePoints, Offset.zero);
      final board = Board([
        for (var i = 0; i < maxBoardPoints ~/ maxStrokePoints; i++)
          BoardStroke(
            id: '$i',
            author: 'jo',
            colour: BoardColour.white,
            width: BoardWidth.thin,
            points: points,
          ),
      ]);
      expect(board.isFull, isTrue);
      board.apply(const RemoveShapes('r', ['3', '3', 'unknown']));
      expect(board.isFull, isFalse);
    });
  });

  group('The eraser', () {
    test('touches every kind of shape on its lines, not inside', () {
      BoardFigure figure(BoardFigureKind kind) => BoardFigure(
        id: 'a',
        author: 'jo',
        colour: BoardColour.white,
        width: BoardWidth.thin,
        kind: kind,
        from: const Offset(1000, 1000),
        to: const Offset(5000, 3000),
      );
      const middle = Offset(3000, 2000);
      final box = figure(BoardFigureKind.rectangle);
      expect(box.isTouchedBy(middle, 100), isFalse);
      expect(box.isTouchedBy(const Offset(3000, 1050), 100), isTrue);
      final oval = figure(BoardFigureKind.ellipse);
      expect(oval.isTouchedBy(middle, 100), isFalse);
      expect(oval.isTouchedBy(const Offset(1000, 1000), 100), isFalse);
      expect(oval.isTouchedBy(const Offset(1050, 2000), 100), isTrue);
      final line = figure(BoardFigureKind.line);
      expect(line.isTouchedBy(middle, 100), isTrue);
      expect(line.isTouchedBy(const Offset(5000, 1000), 100), isFalse);
      expect(figure(BoardFigureKind.arrow).isTouchedBy(middle, 100), isTrue);
    });

    test('takes away what the person drew, and leaves the rest', () {
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [dot('jo', 'own', 500), dot('sam', 'other', 500)],
      );
      board
        ..tool = BoardTool.eraser
        ..drag(Offset.zero, const Offset(9000, 0));
      expect([for (final shape in board.shapes) shape.id], ['other']);
      board.undo();
      expect({for (final shape in board.shapes) shape.id}, {'own', 'other'});
    });

    test('says who drew what someone may not erase', () {
      final board =
          BoardController(
              me: 'jo',
              send: (_) => fail('Nothing to send'),
              shapes: [dot('sam', 'a', 0)],
            )
            ..tool = BoardTool.eraser
            ..drag(Offset.zero, const Offset(90, 0));
      expect(board.denied!.author, 'sam');
      expect(board.canUndo, isFalse);
    });

    test('of a moderator takes away what others drew, and undo restores', () {
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        mayClear: true,
        shapes: [dot('sam', 'a', 0)],
      );
      board
        ..tool = BoardTool.eraser
        ..drag(Offset.zero, const Offset(90, 0));
      expect(board.shapes, isEmpty);
      board.undo();
      // Never as something new, or people could draw in the name of others.
      expect(board.pending.last, isA<RestoreShapes>());
      expect(board.shapes.single.author, 'sam');
    });

    test('a quick move misses nothing on its way', () {
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [for (var i = 0; i < 40; i++) dot('jo', '$i', i * 400)],
      );
      board
        ..tool = BoardTool.eraser
        ..drag(Offset.zero, const Offset(16000, 0));
      expect(board.shapes, isEmpty);
    });

    test('taking it back restores what it touched', () {
      final board =
          BoardController(
              me: 'jo',
              send: (_) => fail('Nothing to send'),
              shapes: [dot('jo', 'own', 0)],
            )
            ..tool = BoardTool.eraser
            ..begin(Offset.zero);
      expect(board.shapes, isEmpty);
      board.cancel();
      expect(board.shapes, hasLength(1));
    });
  });

  group('Undo', () {
    test('a new shape ends what can be done again', () {
      final board = alone()
        ..drag(Offset.zero, const Offset(500, 0))
        ..undo();
      expect(board.canRedo, isTrue);
      board.drag(Offset.zero, const Offset(500, 0));
      expect(board.canRedo, isFalse);
    });

    test('nothing comes back after someone clears the board', () {
      final board = alone()
        ..drag(Offset.zero, const Offset(500, 0))
        ..drag(Offset.zero, const Offset(700, 0))
        ..undo()
        ..receive(const ClearBoard('from someone else'));
      expect(board.canUndo, isFalse);
      expect(board.canRedo, isFalse);
    });

    test('a clear in the middle of erasing brings nothing back', () {
      final room = Room(['jo', 'sam']);
      final [jo, sam] = room.people;
      jo.drag(Offset.zero, const Offset(500, 0));
      room.deliverAll();
      jo
        ..tool = BoardTool.eraser
        ..begin(Offset.zero);
      sam.clear();
      room.deliverAll();
      jo.end();
      expect(jo.canUndo, isFalse);
      expect(jo.shapes, isEmpty);
    });

    test('takes back only what the person did', () {
      final room = Room(['jo', 'sam']);
      final [jo, sam] = room.people;
      jo.drag(Offset.zero, const Offset(500, 0));
      sam.drag(Offset.zero, const Offset(900, 0));
      room.deliverAll();
      jo.undo();
      room.deliverAll();
      expect(sam.shapes.single.author, 'sam');
      expect(jo.canUndo, isFalse);
    });
  });

  group('Together', () {
    test('ten people who draw at once end up with the same board', () {
      for (var seed = 0; seed < 20; seed++) {
        final random = Random(seed);
        final room = Room([for (var i = 0; i < 10; i++) 'person $i']);
        Offset place() =>
            Offset(random.nextInt(16000) * 1.0, random.nextInt(9000) * 1.0);
        for (var step = 0; step < 600; step++) {
          final person = room.people[random.nextInt(10)];
          switch (random.nextInt(20)) {
            case < 9:
              person
                ..tool = BoardTool.values[1 + random.nextInt(5)]
                ..drag(place(), place());
            case < 11:
              person.write(place(), 'Words $step');
            case < 14:
              person
                ..tool = BoardTool.eraser
                ..drag(place(), place());
            case < 17:
              person.undo();
            case < 19:
              person.redo();
            case _:
              if (random.nextInt(10) == 0) person.clear();
          }
          // Each connection is as slow as it likes.
          for (var i = 0; i < 12; i++) {
            room.deliverOne(random);
          }
        }
        room.deliverAll();
        final all = [for (final shape in room.board.shapes) shape.id];
        expect(all, isNotEmpty);
        for (final person in room.people) {
          expect(person.pending, isEmpty);
          expect([for (final shape in person.shapes) shape.id], all);
        }
      }
    });

    test('nothing comes back if the board was cleared during a cut', () {
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [dot('jo', 'a', 0), dot('sam', 'b', 5000)],
      );
      board
        ..tool = BoardTool.eraser
        ..drag(Offset.zero, const Offset(90, 0));
      for (final change in board.pending) {
        board.receive(change);
      }
      // Nobody cleared it: the shape of Sam is still there.
      board.reset([dot('sam', 'b', 5000)]);
      expect(board.canUndo, isTrue);
      board
        ..undo()
        ..reset([]);
      expect(board.canUndo, isFalse);
      expect(board.pending, isEmpty);
      expect(board.shapes, isEmpty);
    });

    test('a confirmed shape stays the object that was drawn', () {
      final board = alone()..drag(Offset.zero, const Offset(500, 0));
      final shape = board.shapes.single as BoardStroke;
      final copy = BoardStroke(
        id: shape.id,
        author: shape.author,
        colour: shape.colour,
        width: shape.width,
        points: shape.points,
      );
      board.receive(AddShapes(board.pending.single.id, [copy]));
      expect(board.pending, isEmpty);
      expect(board.shapes.single, same(shape));
    });

    test('someone who was cut off gets the whole board', () {
      final room = Room(['jo', 'sam']);
      final [jo, sam] = room.people;
      sam.drag(Offset.zero, const Offset(500, 0));
      // Sam's shape has not reached the server, and nothing reaches Sam.
      final server = Board([dot('jo', 'a', 0), dot('jo', 'b', 50)]);
      sam.reset(server.shapes);
      expect(sam.shapes, hasLength(3));
      expect(sam.pending, hasLength(1));
      sam.receive(sam.pending.single);
      expect(sam.shapes, hasLength(3));
      expect(sam.pending, isEmpty);
      expect(jo.shapes, isEmpty);
    });

    test('what the server refuses goes away', () {
      final board = alone()..drag(Offset.zero, const Offset(500, 0));
      board.refuse(board.pending.single.id);
      expect(board.shapes, isEmpty);
    });

    test('a draft of someone else goes once it is finished', () {
      final board = alone()..showDraft('sam', dot('sam', 'a', 0));
      expect(board.shapes, isEmpty);
      expect(board.drafts, hasLength(1));
      board.receive(AddShapes('1', [dot('sam', 'a', 0)]));
      expect(board.shapes, hasLength(1));
      expect(board.drafts, isEmpty);
    });

    test('a place that someone points at fades', () {
      var now = DateTime(2027);
      final board = BoardController(me: 'jo', send: (_) {}, now: () => now)
        ..point('sam', const Offset(1, 1));
      now = now.add(pointerFade ~/ 2);
      board.point('sam', const Offset(2, 2));
      final trail = board.trails['sam']!;
      expect(board.strengthOf(trail.first), closeTo(0.5, 0.01));
      expect(board.strengthOf(trail.last), 1);
      now = now.add(pointerFade ~/ 2);
      expect(board.dropOld(), isTrue);
      expect(board.trails['sam'], hasLength(1));
      expect(board.seen, hasLength(1));
      now = now.add(nameStays);
      expect(board.dropOld(), isFalse);
      expect(board.seen, isEmpty);
      expect(board.trails, isEmpty);
    });

    test('someone who leaves takes their pointer and draft along', () {
      final board = alone()
        ..showDraft('sam', dot('sam', 'a', 0))
        ..point('sam', Offset.zero)
        ..forget('sam');
      expect(board.drafts, isEmpty);
      expect(board.trails, isEmpty);
    });
  });
}
