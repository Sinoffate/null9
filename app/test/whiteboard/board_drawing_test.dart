import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_controller.dart';
import 'package:null9/whiteboard/board_surface.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

void main() {
  const size = Size(803, 451);

  Future<void> show(
    WidgetTester tester,
    BoardController board, {
    Key? key,
    Size size = size,
    List<String>? asked,
    StreamerMode? streamer,
  }) async {
    tester.view
      ..physicalSize = const Size(1000, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (_, child) => streamer == null
            ? child!
            : StreamerScope(mode: streamer, child: child!),
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(
              size: size,
              child: BoardSurface(
                key: key == null ? null : ValueKey(key),
                controller: board,
                hasGrid: true,
                nameOf: (author) {
                  asked?.add(author);
                  return author;
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<Uint8List> pixels(WidgetTester tester) async => (await tester.runAsync(
    () async {
      final layer = tester.renderObject<RenderRepaintBoundary>(
        find
            .ancestor(
              of: find.byType(BoardSurface),
              matching: find.byType(RepaintBoundary),
            )
            .first,
      );
      final image = await layer.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    },
  ))!;

  /// The part of the pixels that differ by more than [by].
  double difference(Uint8List one, Uint8List other, {int by = 3}) {
    expect(one.length, other.length);
    var far = 0;
    for (var i = 0; i < one.length; i++) {
      if ((one[i] - other[i]).abs() > by) far++;
    }
    return far / one.length;
  }

  BoardShape shape(Random random, int number) {
    Offset place() => onBoard(
      Offset(random.nextDouble() * 16000, random.nextDouble() * 9000),
    );
    final id = 's$number';
    final author = number.isEven ? 'jo' : 'kim';
    final colour = BoardColour.values[number % BoardColour.values.length];
    final width = BoardWidth.values[number % BoardWidth.values.length];
    final from = place();
    return switch (number % 3) {
      0 => BoardText(
        id: id,
        author: author,
        colour: colour,
        width: width,
        start: from,
        words: 'fjord $number',
      ),
      1 => BoardFigure(
        id: id,
        author: author,
        colour: colour,
        width: width,
        kind: BoardFigureKind.values[number % BoardFigureKind.values.length],
        from: from,
        to: onBoard(from + const Offset(1500, 900)),
      ),
      _ => BoardStroke(
        id: id,
        author: author,
        colour: colour,
        width: width,
        points: [
          for (var i = 0; i < 8; i++)
            onBoard(from + Offset(i * 200, random.nextDouble() * 900)),
        ],
      ),
    };
  }

  Future<void> wheel(WidgetTester tester, double by) async {
    final mouse = TestPointer(9, PointerDeviceKind.mouse)
      ..hover(tester.getCenter(find.byType(BoardSurface)));
    await tester.sendEventToBinding(mouse.scroll(Offset(0, by)));
    await tester.pump();
  }

  for (final zoomed in [false, true]) {
    testWidgets('looks the same after many changes as when it is drawn at once'
        '${zoomed ? ', zoomed in' : ''}', (tester) async {
      final random = Random(7);
      final shapes = [for (var i = 0; i < 60; i++) shape(random, i)];
      final board = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: shapes.take(40),
      );
      await show(tester, board, key: GlobalKey());
      if (zoomed) {
        await wheel(tester, -300);
        await tester.pumpAndSettle(const Duration(milliseconds: 200));
      }
      for (var i = 0; i < 20; i++) {
        board.receive(
          i.isEven
              ? AddShapes('a$i', [shapes[40 + i]])
              : RemoveShapes('r$i', [
                  's${random.nextInt(40)}',
                  's${random.nextInt(40)}',
                ]),
        );
        await tester.pump();
      }
      final changed = await pixels(tester);

      await tester.pumpWidget(const SizedBox());
      final same = BoardController(
        me: 'jo',
        send: (_) {},
        shapes: board.shapes,
      );
      await show(tester, same, key: GlobalKey());
      if (zoomed) {
        await wheel(tester, -300);
        await tester.pumpAndSettle(const Duration(milliseconds: 200));
      }
      final atOnce = await pixels(tester);
      // Smooth edges come out a little different when only a part is drawn.
      expect(difference(changed, atOnce), lessThan(0.0015));
      expect(difference(changed, atOnce, by: 96), 0);
    });
  }

  testWidgets('moves along while the person zooms, and is sharp afterwards', (
    tester,
  ) async {
    final random = Random(3);
    final board = BoardController(
      me: 'jo',
      send: (_) {},
      shapes: [for (var i = 0; i < 40; i++) shape(random, i)],
    );
    await show(tester, board, key: GlobalKey());
    for (final by in [-200.0, -200.0, 250.0]) {
      await wheel(tester, by);
      // Someone else goes on meanwhile.
      board.receive(
        AddShapes('a$by${random.nextInt(99)}', [
          shape(random, 100 + random.nextInt(900)),
        ]),
      );
      await tester.pump();
      final moving = await pixels(tester);
      await tester.pump(const Duration(milliseconds: 200));
      final still = await pixels(tester);
      // Nothing is missing, such as what was out of sight before.
      expect(difference(moving, still), inExclusiveRange(0, 0.12));
    }
  });

  testWidgets('goes along with the size of its place', (tester) async {
    final random = Random(3);
    final shapes = [for (var i = 0; i < 40; i++) shape(random, i)];
    BoardController all() =>
        BoardController(me: 'jo', send: (_) {}, shapes: shapes);
    final key = GlobalKey();
    final board = all();
    await show(tester, board, key: key, size: const Size(400, 225));
    await show(tester, board, key: key);
    await tester.pump(const Duration(milliseconds: 200));
    final grown = await pixels(tester);
    await tester.pumpWidget(const SizedBox());
    await show(tester, all(), key: GlobalKey());
    expect(difference(grown, await pixels(tester)), 0);
  });

  testWidgets('hides invites and the address while someone streams', (
    tester,
  ) async {
    final settings = Settings(FakeSettingsStore());
    final streamer = StreamerMode(
      settings,
      FakeCallService(),
      addressOf: () => 'voice.example.org',
    );
    addTearDown(streamer.dispose);
    BoardController having(String done, String draft) {
      BoardText text(String id, double top, String words) => BoardText(
        id: id,
        author: 'kim',
        colour: BoardColour.white,
        width: BoardWidth.medium,
        start: Offset(500, top),
        words: words,
      );
      return BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [text('a', 500, done), text('b', 2000, 'Nest')],
      )..showDraft('kim', text('c', 4000, draft));
    }

    final board = having(
      'On voice.example.org',
      'Come: friends.example.org#Abc123',
    );
    Future<Uint8List> look(BoardController board) async {
      await show(tester, board, key: GlobalKey(), streamer: streamer);
      final seen = await pixels(tester);
      return seen;
    }

    final open = await look(board);
    expect(find.bySemanticsLabel(RegExp('voice.example.org')), findsOneWidget);
    StreamerMode.setUse(settings, StreamerModeUse.always);
    await tester.pump();
    final hidden = await pixels(tester);
    expect(find.bySemanticsLabel(RegExp('voice.example.org')), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('On .address hidden., Nest')),
      findsOneWidget,
    );
    expect(difference(open, hidden), greaterThan(0.002));
    await tester.pumpWidget(const SizedBox());
    final plain = await look(
      having('On (address hidden)', 'Come: (invite hidden)'),
    );
    expect(difference(hidden, plain), lessThan(0.0015));
    expect(difference(hidden, plain, by: 96), 0);
  });

  testWidgets('asks for the name of each person once', (tester) async {
    final random = Random(3);
    final asked = <String>[];
    await show(
      tester,
      BoardController(
        me: 'jo',
        send: (_) {},
        shapes: [for (var i = 0; i < 40; i++) shape(random, i)],
      ),
      asked: asked,
    );
    expect(asked, unorderedEquals(['jo', 'kim']));
  });
}
