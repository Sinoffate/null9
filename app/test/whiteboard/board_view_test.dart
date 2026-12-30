import 'dart:io';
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
    return box.topLeft + place * (box.width / boardSize.width);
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

    await tester.tap(find.byTooltip('Rectangle'));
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
            BoardSurface(
              controller: board,
              nameOf: (author) => author,
              onWrite: (_) {},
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
    // The finger that is left does not draw either.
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
    expect(points.first, near(boardSize.center(Offset.zero)));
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

  testWidgets('writes words where the person tapped', (tester) async {
    final board = alone();
    await show(tester, board);
    await tester.tap(find.byTooltip('Words'));
    await tester.pump();
    await tester.tapAt(at(tester, const Offset(3000, 4000)));
    await tester.pumpAndSettle();
    final write = find.widgetWithText(FilledButton, 'Write it');
    expect(tester.widget<FilledButton>(write).enabled, isFalse);
    await tester.enterText(find.byType(TextField), 'x' * 301);
    await tester.pump();
    expect(find.text('1 characters too many'), findsNothing);
    expect(find.text('1 character too many'), findsOneWidget);
    expect(tester.widget<FilledButton>(write).enabled, isFalse);
    await tester.enterText(find.byType(TextField), 'Base here');
    await tester.pump();
    await tester.tap(write);
    await tester.pumpAndSettle();
    final text = board.shapes.single as BoardText;
    expect(text.words, 'Base here');
    expect(text.place, near(const Offset(3000, 4000)));
    expect(
      find.bySemanticsLabel(
        'Whiteboard with 1 shape. Written on it: Base here',
      ),
      findsOneWidget,
    );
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
    await show(tester, alone());
    expect(find.byTooltip('Clear the board'), findsNothing);

    final board = BoardController(
      me: 'jo',
      send: (_) {},
      mayClear: true,
      shapes: [dot('sam', 'a', 0)],
    );
    await show(tester, board);
    await tester.tap(find.byTooltip('Clear the board'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(board.shapes, hasLength(1));
    await tester.tap(find.byTooltip('Clear the board'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear it'));
    await tester.pumpAndSettle();
    expect(board.shapes, isEmpty);
  });

  testWidgets('says who can see the board, and shows no lock', (tester) async {
    await show(tester, alone());
    expect(
      find.text('Whoever runs this server can see this board.'),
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
    expect(find.byTooltip('Pen'), findsNothing);
    expect(
      find.text('You can watch, but you may not draw here.'),
      findsOneWidget,
    );
    await tester.drag(surface, const Offset(100, 0));
    expect(board.shapes, isEmpty);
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
    now = now.add(pointerFade);
    await tester.pump(pointerFade);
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
        return [
          for (final x in [4000, 12000])
            () {
              final at = image.width * x ~/ 16000;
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
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Save as a picture'));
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
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Save as a picture'));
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
