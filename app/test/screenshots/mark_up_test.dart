import 'dart:ui' show Tristate;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screenshots/drawing.dart';
import 'package:null9/screenshots/mark_up.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import 'pictures.dart';

void main() {
  late Drawing drawing;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(900, 700),
  }) async {
    drawing = Drawing(picture(400, 300));
    addTearDown(drawing.dispose);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(body: MarkUp(drawing: drawing)),
      ),
    );
    await settle(tester);
  }

  /// The picture itself, without the empty room beside it.
  Rect place(WidgetTester tester) => tester.getRect(
    find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Picture',
      ),
      matching: find.byType(GestureDetector),
    ),
  );

  Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
    final box = place(tester);
    final scale = box.width / 400;
    await tester.dragFrom(
      box.topLeft + from * scale,
      (to - from) * scale,
      touchSlopX: 0,
      touchSlopY: 0,
    );
    await tester.pump();
  }

  void expectNear(Offset got, Offset wanted) =>
      expect((got - wanted).distance, lessThan(1), reason: '$got, $wanted');

  testWidgets('every tool draws what its name says', (tester) async {
    await open(tester);
    for (final kind in [
      MarkKind.arrow,
      MarkKind.box,
      MarkKind.pen,
      MarkKind.cover,
    ]) {
      await tester.tap(find.byTooltip(kind.title));
      await tester.pump();
      await drag(tester, const Offset(50, 60), const Offset(150, 100));
      final mark = drawing.marks.last;
      expect(mark.kind, kind);
      expectNear(mark.points.first, const Offset(50, 60));
      expectNear(mark.points.last, const Offset(150, 100));
    }
    expect(drawing.marks, hasLength(4));
    expect(drawing.marks.last.color, const Color(0xFF000000));
  });

  testWidgets('text goes where the person pressed', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip(MarkKind.text.title));
    await tester.pump();
    final box = place(tester);
    await tester.tapAt(box.topLeft + const Offset(80, 40) * (box.width / 400));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' look here ');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(drawing.marks.single.text, 'look here');
    expectNear(drawing.marks.single.points.single, const Offset(80, 40));
  });

  testWidgets('what is there can be moved, undone and deleted', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip(MarkKind.cover.title));
    await tester.pump();
    await drag(tester, const Offset(50, 60), const Offset(150, 100));
    await tester.tap(find.byTooltip('Move'));
    await tester.pump();
    await drag(tester, const Offset(100, 80), const Offset(120, 110));
    expectNear(drawing.marks.single.points.first, const Offset(70, 90));
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expectNear(drawing.marks.single.points.first, const Offset(50, 60));
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump();
    await drag(tester, const Offset(100, 100), const Offset(100, 100.1));
    await tester.tap(find.byTooltip('Delete what is chosen'));
    await tester.pump();
    expect(drawing.marks, isEmpty);
  });

  testWidgets('the keyboard alone is enough', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip(MarkKind.cover.title));
    await tester.pump();
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == 'Picture',
          ),
          matching: find.byType(GestureDetector),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final before = drawing.marks.single;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final moved = drawing.marks.single;
    expect(moved.points.first.dx, greaterThan(before.points.first.dx));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(drawing.marks.single.points.first, moved.points.first);
    expect(
      drawing.marks.single.points.last.dy,
      greaterThan(moved.points.last.dy),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(drawing.marks, isEmpty);
  });

  testWidgets('a screen reader hears what is on the picture', (tester) async {
    await open(tester);
    drawing.add(
      const Mark(MarkKind.box, [
        Offset(10, 10),
        Offset(90, 90),
      ], color: Color(0xFF000000)),
    );
    await tester.pump();
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label == 'Picture' &&
            node.value.contains('One thing is drawn on it') &&
            node.flagsCollection.isFocused == Tristate.isTrue,
      ),
      findsOne,
    );
  });

  testWidgets('everything fits on a phone', (tester) async {
    await open(tester, size: const Size(390, 844));
    expect(tester.takeException(), isNull);
    for (final button in find.byType(IconButton).evaluate()) {
      final box = tester.getRect(find.byWidget(button.widget));
      expect(box.left >= 0 && box.right <= 390, isTrue);
    }
    expect(place(tester).width, greaterThan(300));
  });
}
