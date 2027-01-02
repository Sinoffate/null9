import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/part_in_screen.dart';
import 'package:null9/call/screen_part.dart';
import 'package:null9/call/share_preview.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/screen_part/part_page.dart';

void main() {
  late ValueNotifier<PictureSize> screen;
  late Completer<void> over;
  late StreamController<PreviewPicture> pictures;
  late List<ScreenPart?> chosen;

  setUp(() {
    screen = ValueNotifier((width: 1920, height: 1080));
    pictures = StreamController.broadcast();
    chosen = [];
  });

  Future<void> open(WidgetTester tester, {ScreenPart? start}) async {
    over = Completer();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen.add(
              await choosePart(
                context,
                ScreenLook(
                  size: screen,
                  pictures: pictures.stream,
                  onSize: (_, _) {},
                  over: over.future,
                ),
                start: start,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  final picture = find.byWidgetPredicate(
    (widget) =>
        widget is CustomPaint && widget.foregroundPainter is FramePainter,
  );

  ScreenPart part(WidgetTester tester) =>
      (tester.widget<CustomPaint>(picture).foregroundPainter! as FramePainter)
          .part;

  /// Where this dot of the screen is in the window.
  Offset dot(WidgetTester tester, double x, double y) {
    final place = tester.getRect(picture);
    return place.topLeft +
        Offset(x * place.width / 1920, y * place.height / 1080);
  }

  Future<void> pull(WidgetTester tester, Offset from, Offset to) async {
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
    await mouse.moveTo(to);
    await mouse.up();
    await tester.pumpAndSettle();
  }

  final start = ScreenPart.between(
    400,
    200,
    1200,
    800,
    of: (width: 1920, height: 1080),
  );

  testWidgets('shows a picture of the screen while it is open', (tester) async {
    await open(tester);
    expect(pictures.hasListener, isTrue);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(pictures.hasListener, isFalse);
    expect(chosen, [null]);
  });

  testWidgets('a pull inside moves the frame', (tester) async {
    await open(tester, start: start);
    await pull(tester, dot(tester, 800, 500), dot(tester, 1000, 600));
    expect(part(tester).size, start.size);
    expect(part(tester).left, closeTo(600, 4));
    expect(part(tester).top, closeTo(300, 4));
  });

  testWidgets('a pull on a corner or an edge changes the size', (tester) async {
    await open(tester, start: start);
    await pull(tester, dot(tester, 1200, 800), dot(tester, 1400, 900));
    expect((part(tester).left, part(tester).top), (400, 200));
    expect(part(tester).right, closeTo(1400, 4));
    expect(part(tester).bottom, closeTo(900, 4));
    await pull(tester, dot(tester, 400, 500), dot(tester, 300, 700));
    expect(part(tester).left, closeTo(300, 4));
    expect(part(tester).top, 200);
    expect(part(tester).right, closeTo(1400, 4));
  });

  testWidgets('a pull outside draws a new frame', (tester) async {
    await open(tester, start: start);
    await pull(tester, dot(tester, 1800, 1000), dot(tester, 1300, 600));
    expect(part(tester).left, closeTo(1300, 4));
    expect(part(tester).top, closeTo(600, 4));
    expect(part(tester).right, closeTo(1800, 4));
    expect(part(tester).bottom, closeTo(1000, 4));
  });

  testWidgets('a press outside changes nothing', (tester) async {
    await open(tester, start: start);
    await tester.tapAt(dot(tester, 1800, 1000));
    await tester.pumpAndSettle();
    expect(part(tester), start);
  });

  testWidgets('the keyboard moves the frame and changes its size', (
    tester,
  ) async {
    await open(tester, start: start);
    expect(find.textContaining('Arrow keys').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect((part(tester).left, part(tester).top), (410, 190));
    expect(part(tester).size, start.size);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(part(tester).size, (width: 800, height: 700));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(find.textContaining('Arrow keys').hitTestable(), findsNothing);
  });

  testWidgets('a screen reader hears the part, then only what changes', (
    tester,
  ) async {
    await open(tester, start: start);
    expect(
      tester.getSemantics(find.bySemanticsLabel('The part that viewers see')),
      isSemantics(
        value: '800 by 600, 400 from the left, 200 from the top',
        isFocusable: true,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(
      tester.takeAnnouncements().map((one) => one.message),
      contains('410 from the left'),
    );
  });

  testWidgets('gives the ready-made part that was chosen', (tester) async {
    await open(tester);
    await tester.tap(find.text('Left half'));
    await tester.pumpAndSettle();
    expect(find.text('960 × 1080'), findsOneWidget);
    await tester.tap(find.text('Use this part'));
    await tester.pumpAndSettle();
    expect(chosen.single, ScreenPart.leftHalf(screen.value));
  });

  testWidgets('Escape goes back without a change', (tester) async {
    await open(tester, start: start);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(chosen, [null]);
  });

  testWidgets('starts anew when the screen changes', (tester) async {
    await open(tester, start: start);
    screen.value = (width: 1280, height: 1024);
    await tester.pumpAndSettle();
    expect(part(tester), ScreenPart.middle(screen.value));
  });

  testWidgets('closes when the share has ended', (tester) async {
    await open(tester);
    over.complete();
    await tester.pumpAndSettle();
    expect(find.byType(PartPage), findsNothing);
    expect(chosen, [null]);
  });

  testWidgets('has room on a small window with large text', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(480, 420);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
