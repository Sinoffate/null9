import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screenshots/part_picker.dart';

import 'pictures.dart';

void main() {
  late List<Rectangle<int>> picked;
  late int closed;

  /// Two screens beside each other, the right one lower and with a place below zero.
  Future<void> open(WidgetTester tester) async {
    picked = [];
    closed = 0;
    tester.view
      ..physicalSize = const Size(700, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: PartPicker(
          screens: [
            screen(picture(400, 300), left: -400),
            screen(picture(300, 200), top: 50),
          ],
          onPicked: picked.add,
          onClosed: () => closed++,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> hover(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(at);
    await tester.pump();
  }

  testWidgets('Enter takes the screen with the mouse on it', (tester) async {
    await open(tester);
    await hover(tester, const Offset(500, 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(picked, [const Rectangle(0, 50, 300, 200)]);
  });

  testWidgets('a part can go over several screens, in any direction', (
    tester,
  ) async {
    await open(tester);
    await tester.dragFrom(
      const Offset(450, 200),
      const Offset(-100, -80),
      kind: PointerDeviceKind.mouse,
    );
    expect(picked, [const Rectangle(-50, 120, 100, 80)]);
  });

  testWidgets('a click alone picks nothing', (tester) async {
    await open(tester);
    await tester.tapAt(const Offset(100, 100));
    await tester.pump();
    expect(picked, isEmpty);
    expect(find.textContaining('Drag over a part'), findsOneWidget);
  });

  testWidgets('the keyboard alone is enough', (tester) async {
    await open(tester);
    // The first press puts a part in the middle of the screen.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('200 × 150'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(picked, [const Rectangle(-280, 75, 200, 170)]);
  });

  testWidgets('Escape and the right button close it', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tapAt(const Offset(100, 100), buttons: kSecondaryButton);
    expect(closed, 2);
    expect(picked, isEmpty);
  });

  testWidgets('a screen reader hears what is picked', (tester) async {
    await open(tester);
    expect(
      tester.getSemantics(find.byType(PartPicker)),
      isSemantics(
        label: 'Pick a part of the screen',
        value: 'Nothing is picked yet',
      ),
    );
  });
}
