import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_controller.dart';
import 'package:null9/whiteboard/board_surface.dart';
import 'package:null9/whiteboard/board_view.dart';

import 'board_parts.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    BoardController controller, {
    Size size = const Size(1200, 800),
    FileSaver saver = const _Saver(),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: BoardView(
            controller: controller,
            name: 'Raid plan',
            channel: 'Workshop',
            nameOf: (author) => author.toUpperCase(),
            saver: saver,
          ),
        ),
      ),
    );
  }

  final surface = find.byType(BoardSurface);

  /// The point of the screen that shows [place] while the whole board is visible.
  Offset at(WidgetTester tester, Offset place) {
    final box = tester.getRect(surface);
    final scale = min(
      box.width / boardSize.width,
      box.height / boardSize.height,
    );
    return box.center + (place - boardSize.center(Offset.zero)) * scale;
  }

  Matcher near(Offset place) => isA<Offset>().having(
    (it) => (it - place).distance,
    'distance to $place',
    lessThan(30),
  );

  testWidgets('draws where the pointer is', (tester) async {
    final board = alone();
    await show(tester, board);
    final mouse = await tester.startGesture(
      at(tester, const Offset(1000, 1000)),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(at(tester, const Offset(5000, 3000)));
    await mouse.up();
    await tester.pump();
    final stroke = board.shapes.single as BoardStroke;
    expect(stroke.points.first, near(const Offset(1000, 1000)));
    expect(stroke.points.last, near(const Offset(5000, 3000)));

    await tester.tap(find.byTooltip('Rectangle (S)'));
    await tester.pump();
    await tester.dragFrom(
      at(tester, const Offset(2000, 2000)),
      const Offset(200, 100),
      touchSlopX: 0,
      touchSlopY: 0,
    );
    expect((board.shapes.last as BoardFigure).kind, BoardFigureKind.rectangle);
  });

  testWidgets('a right click draws nothing', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(
      surface,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    expect(board.shapes, isEmpty);
  });

  testWidgets('keeps the strokes of a finger from scrolling a list', (
    tester,
  ) async {
    final board = alone();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: ListView(
          controller: scroll,
          children: [
            SizedBox(
              height: 300,
              child: BoardSurface(
                controller: board,
                nameOf: (author) => author,
              ),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    await tester.drag(surface, const Offset(0, -150));
    expect(scroll.offset, 0);
    expect(board.shapes, hasLength(1));
  });

  testWidgets('two fingers zoom in, and draw nothing', (tester) async {
    final board = alone();
    await show(tester, board, size: const Size(400, 800));
    final middle = tester.getCenter(surface);
    final one = await tester.startGesture(middle - const Offset(20, 0));
    await one.moveBy(const Offset(-10, 0));
    final two = await tester.startGesture(
      middle + const Offset(30, 0),
      pointer: 7,
    );
    await one.moveBy(const Offset(-30, 0));
    await two.moveBy(const Offset(30, 0));
    await one.up();
    // The finger that is left only moves the board.
    await two.moveBy(const Offset(30, 30));
    await two.up();
    await tester.pump();
    expect(board.shapes, isEmpty);
    expect(board.drafts, isEmpty);

    // Twice as large around the middle, so half as far on the board.
    await tester.dragFrom(
      middle,
      const Offset(50, 0),
      touchSlopX: 0,
      touchSlopY: 0,
    );
    final points = (board.shapes.single as BoardStroke).points;
    final width = tester.getSize(surface).width;
    // The finger that was left moved the board 30 pixels to the right.
    expect(points.first, near(const Offset(7400, 4500)));
    expect(
      (points.last - points.first).dx,
      closeTo(50 / width * boardSize.width / 2, 60),
    );

    await tester.tap(find.byTooltip('Show the whole board'));
    await tester.pump();
    expect(find.byTooltip('Show the whole board'), findsNothing);
  });

  testWidgets('the wheel zooms where the mouse is', (tester) async {
    final board = alone();
    await show(tester, board);
    const spot = Offset(4000, 3000);
    final place = at(tester, spot);
    final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(place);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -300)));
    await tester.pump();
    expect(find.byTooltip('Show the whole board'), findsOneWidget);
    await tester.tapAt(place);
    expect((board.shapes.single as BoardStroke).points.single, near(spot));
  });

  testWidgets('writes and changes words in place', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(find.byTooltip('Text (T)'));
    await tester.pump();
    final place = at(tester, const Offset(3000, 4000));
    await tester.tapAt(place);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'x' * 300);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      hasLength(maxTextCharacters),
    );
    await tester.enterText(find.byType(TextField), 'Base here');
    // The letters of tools are only letters now.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    expect(board.tool, BoardTool.text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    final text = board.shapes.single as BoardText;
    expect(text.words, 'Base here');
    expect(
      find.bySemanticsLabel(
        'Whiteboard Raid plan. Drawn by JO. Written on it: Base here',
      ),
      findsOneWidget,
    );

    await tester.tapAt(place);
    await tester.pump();
    expect(board.shapes, isEmpty);
    await tester.enterText(find.byType(TextField), 'Our base');
    // A press elsewhere finishes, and starts nothing new.
    await tester.tapAt(at(tester, const Offset(12000, 8000)));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect((board.shapes.single as BoardText).words, 'Our base');

    await tester.tapAt(place);
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Something else');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect((board.shapes.single as BoardText).words, 'Our base');
    // The keys work again.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    expect(board.tool, BoardTool.eraser);
  });

  testWidgets('keeps words that can not go on the board yet', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(find.byTooltip('Text (T)'));
    await tester.tapAt(at(tester, const Offset(3000, 4000)));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Meet at the bridge');
    board.isConnected = false;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Meet at the bridge'), findsOneWidget);
    board.isConnected = true;
    await tester.pump();
    await tester.tapAt(at(tester, const Offset(12000, 8000)));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect((board.shapes.single as BoardText).words, 'Meet at the bridge');
  });

  testWidgets('two fingers on a touchpad zoom, and scroll no list', (
    tester,
  ) async {
    final board = alone();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: ListView(
          controller: scroll,
          children: [
            SizedBox(
              height: 300,
              child: BoardSurface(
                controller: board,
                nameOf: (author) => author,
              ),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    const spot = Offset(6000, 4000);
    final place = at(tester, spot);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(place);
    await pad.panZoomUpdate(place, scale: 2);
    await pad.panZoomUpdate(place, scale: 2, pan: const Offset(0, -20));
    await pad.panZoomEnd();
    await tester.pump();
    expect(scroll.offset, 0);
    expect(find.byTooltip('Show the whole board'), findsOneWidget);
    await tester.tapAt(place + const Offset(0, -20));
    expect((board.shapes.single as BoardStroke).points.single, near(spot));
  });

  testWidgets('a second press on a tool switches to its other one', (
    tester,
  ) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(find.byTooltip('Line (L)'));
    await tester.pump();
    expect(board.tool, BoardTool.line);
    await tester.tap(find.byTooltip('Line (L). Press again for an arrow'));
    await tester.pump();
    expect(board.tool, BoardTool.arrow);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    expect(board.tool, BoardTool.arrow);
  });

  testWidgets('moves the view while the space bar is held', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(surface);
    final spot = at(tester, const Offset(4000, 3000));
    final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(spot);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -300)));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.dragFrom(
      spot,
      const Offset(60, 0),
      touchSlopX: 0,
      touchSlopY: 0,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(board.shapes, hasLength(1));
    await tester.tapAt(spot + const Offset(60, 0));
    expect(
      (board.shapes.last as BoardStroke).points.single,
      near(const Offset(4000, 3000)),
    );
  });

  testWidgets('a finger moves the board for someone who draws with a pen', (
    tester,
  ) async {
    final board = alone();
    await show(tester, board, size: const Size(400, 800));
    await tester.tap(surface, kind: PointerDeviceKind.stylus);
    expect(board.shapes, hasLength(1));
    await tester.tap(surface);
    expect(board.shapes, hasLength(1));
  });

  testWidgets('says what to do on an empty board, and why tools are off', (
    tester,
  ) async {
    final board = alone();
    const hint = 'Draw something. Everyone in Workshop sees it.';
    await show(tester, board);
    expect(find.text(hint), findsOneWidget);
    board.showDraft('sam', dot('sam', 'a', 0));
    await tester.pump();
    expect(find.text(hint), findsNothing);
    board.isConnected = false;
    await tester.pump();
    expect(find.text('Reconnecting'), findsOneWidget);
    await tester.tap(find.byTooltip('Text (T)'));
    expect(board.tool, BoardTool.pen);
    board
      ..isConnected = true
      ..forget('sam');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('chooses a color and a width', (tester) async {
    final board = alone();
    await show(tester, board, size: const Size(390, 780));
    await tester.tap(find.text('White, medium'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Yellow'));
    await tester.tap(find.text('Thick'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Yellow, thick'), findsOneWidget);
    expect((board.colour, board.width), (BoardColour.yellow, BoardWidth.thick));
  });

  testWidgets('the keyboard undoes and does again', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(surface);
    await tester.pump();
    Future<void> press({bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    await press();
    expect(board.shapes, isEmpty);
    await press(shift: true);
    expect(board.shapes, hasLength(1));
  });

  testWidgets('clears only after a question, and only for some', (
    tester,
  ) async {
    Future<void> openMenu() async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
    }

    await show(tester, alone());
    await openMenu();
    expect(find.text('Clear the board…'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    final board = BoardController(
      me: 'jo',
      send: (_) {},
      mayClear: true,
      shapes: [dot('sam', 'a', 0)],
    );
    await show(tester, board);
    await openMenu();
    await tester.tap(find.text('Clear the board…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(board.shapes, hasLength(1));
    await openMenu();
    await tester.tap(find.text('Clear the board…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear it'));
    await tester.pumpAndSettle();
    expect(board.shapes, isEmpty);
  });

  testWidgets('says who can see the board, and shows no lock', (tester) async {
    await show(tester, alone());
    expect(
      find.text('Whoever runs this server can read this board'),
      findsOneWidget,
    );
    expect(find.textContaining('ncrypted'), findsNothing);
  });

  testWidgets('has no tools for someone who may only watch', (tester) async {
    final board = BoardController(
      me: 'jo',
      send: (_) => fail('Nothing to send'),
      mayDraw: false,
    );
    await show(tester, board);
    expect(find.byTooltip('Pen (P)'), findsNothing);
    expect(find.text('You can look, but not draw'), findsOneWidget);
    await tester.drag(surface, const Offset(100, 0));
    expect(board.shapes, isEmpty);
  });

  testWidgets('a moderator who may not draw can still erase', (tester) async {
    for (final size in const [Size(1200, 800), Size(390, 700)]) {
      final sent = <BoardChange>[];
      final board = BoardController(
        me: 'jo',
        send: sent.add,
        mayDraw: false,
        mayClear: true,
        shapes: [dot('sam', 'a', 0)],
      );
      await show(tester, board, size: size);
      expect(find.byTooltip('Pen (P)'), findsNothing);
      expect(find.text('You can erase, but not draw'), findsOneWidget);
      // The pen is chosen at first, and must not do anything.
      board.drag(Offset.zero, const Offset(500, 500));
      expect(sent, isEmpty);
      expect(board.write(Offset.zero, 'words'), isFalse);
      await tester.tap(find.byTooltip('Eraser (E)'));
      await tester.pump();
      await tester.tapAt(at(tester, const Offset(20, 20)));
      await tester.pump();
      expect(board.shapes, isEmpty);
      expect(sent.single, isA<RemoveShapes>());
      await tester.tap(find.byTooltip('Undo (Ctrl+Z)'));
      await tester.pump();
      expect(board.shapes, hasLength(1));
      // Let go of the board, so that the next one starts fresh.
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('fits a small phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, alone(), size: const Size(320, 568));
    expect(tester.takeException(), isNull);
    await show(tester, alone(), size: const Size(740, 360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('stops drawing frames once a pointer has faded', (tester) async {
    var now = DateTime(2027);
    final board = BoardController(me: 'jo', send: (_) {}, now: () => now);
    await show(tester, board);
    board.point('sam', const Offset(500, 500));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
    now = now.add(nameStays);
    await tester.pump(nameStays);
    await tester.pump();
    expect(board.trails, isEmpty);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('shows what was drawn, erased and brought back', (tester) async {
    final board = BoardController(me: 'jo', send: (_) {}, mayClear: true);
    await show(tester, board);
    Future<List<Color>> colours() async {
      await tester.pump();
      return (await tester.runAsync(() async {
        final layer = tester.firstRenderObject<RenderRepaintBoundary>(
          find.descendant(of: surface, matching: find.byType(RepaintBoundary)),
        );
        final image = await layer.toImage();
        final pixels = (await image.toByteData())!;
        final scale = min(image.width / 16000, image.height / 9000);
        return [
          for (final x in [4000, 12000])
            () {
              final at = (image.width / 2 + (x - 8000) * scale).round();
              final start = (image.height ~/ 2 * image.width + at) * 4;
              return Color.fromARGB(
                pixels.getUint8(start + 3),
                pixels.getUint8(start),
                pixels.getUint8(start + 1),
                pixels.getUint8(start + 2),
              );
            }(),
        ];
      }))!;
    }

    void line(double x, BoardColour colour) => board
      ..tool = BoardTool.line
      ..width = BoardWidth.thick
      ..colour = colour
      ..drag(Offset(x, 1000), Offset(x, 8000));
    final red = BoardColour.red.colour, blue = BoardColour.blue.colour;

    expect(await colours(), [boardColour, boardColour]);
    line(4000, BoardColour.red);
    expect(await colours(), [red, boardColour]);
    line(12000, BoardColour.blue);
    expect(await colours(), [red, blue]);
    board
      ..tool = BoardTool.eraser
      ..drag(const Offset(3000, 4000), const Offset(5000, 4000));
    expect(await colours(), [boardColour, blue]);
    board.undo();
    expect(await colours(), [red, blue]);
    board.clear();
    expect(await colours(), [boardColour, boardColour]);
  });

  testWidgets('saves a picture of the whole board', (tester) async {
    final folder = Directory.systemTemp.createTempSync('board');
    addTearDown(() => folder.deleteSync(recursive: true));
    final board = BoardController(
      me: 'jo',
      send: (_) {},
      shapes: [
        BoardFigure(
          id: 'a',
          author: 'jo',
          colour: BoardColour.red,
          width: BoardWidth.thick,
          kind: BoardFigureKind.line,
          from: const Offset(0, 4500),
          to: const Offset(16000, 4500),
        ),
      ],
    );
    final file = File('${folder.path}/board.png');
    await show(tester, board, saver: _Saver(file));
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Save as a picture…'));
      await tester.pump();
      while (!file.existsSync() || file.lengthSync() == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (1920, 1080));
      final pixels = (await image.toByteData())!;
      Color at(int x, int y) {
        final start = (y * image.width + x) * 4;
        return Color.fromARGB(
          pixels.getUint8(start + 3),
          pixels.getUint8(start),
          pixels.getUint8(start + 1),
          pixels.getUint8(start + 2),
        );
      }

      expect(at(960, 540), BoardColour.red.colour);
      expect(at(960, 200), boardColour);
    });
    await tester.pump();
  });

  testWidgets('says when a picture could not be saved', (tester) async {
    await show(tester, alone());
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Save as a picture…'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.textContaining('could not be saved'), findsOneWidget);
  });
}

class _Saver implements FileSaver {
  const _Saver([this.file]);

  /// Without one, nothing can be saved.
  final File? file;

  @override
  Future<bool> save(String name, Future<void> Function(File) download) async {
    final file = this.file;
    if (file == null) throw const FileSystemException('Full');
    await download(file);
    return true;
  }
}
