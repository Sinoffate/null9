import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/terminal/terminal_screen.dart';
import 'package:null9/terminal/terminal_text.dart';

import 'fake_terminal.dart';

void main() {
  late TerminalScreen screen;
  String? selected;
  final font = TerminalFont(10);

  setUp(() {
    screen = TerminalScreen();
    selected = null;
  });

  /// A window with room for 10 rows.
  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 400,
          height: 130,
          child: TerminalText(
            screen: screen,
            font: font,
            padding: EdgeInsets.zero,
            onSelected: (text) => selected = text,
          ),
        ),
      ),
    ),
  );

  TerminalPicture full(int number, {int firstLine = 0, int lines = 0}) =>
      TerminalPicture(
        number: number,
        isWhole: true,
        left: TerminalLeft.nothing,
        columns: 20,
        height: 5,
        cursor: const TerminalPlace(row: 4, column: 2),
        firstLine: firstLine,
        lines: [
          for (var i = 0; i < lines; i++) [run('line ${firstLine + i}')],
        ],
        rows: [
          for (var i = 0; i < 5; i++)
            TerminalRow(place: i, runs: [run('row $i of $number')]),
        ],
      );

  Finder text(String text) => find.text('$text\n', findRichText: true);

  testWidgets('shows the rows from the top, and lines above them', (
    tester,
  ) async {
    screen.add(full(1));
    await show(tester);
    expect(tester.getTopLeft(text('row 0 of 1')).dy, 0);
    expect(tester.getTopLeft(text('row 4 of 1')).dy, 4 * font.height);
    screen.add(full(2, lines: 2));
    await tester.pump();
    expect(tester.getTopLeft(text('line 0')).dy, 0);
    expect(tester.getTopLeft(text('row 4 of 2')).dy, 6 * font.height);
  });

  testWidgets('goes along with what is new, unless the person scrolled', (
    tester,
  ) async {
    screen.add(full(1, lines: 50));
    await show(tester);
    await tester.pump();
    expect(tester.getBottomLeft(text('row 4 of 1')).dy, 130);
    expect(find.text('Back to now'), findsNothing);

    await tester.drag(find.byType(TerminalText), const Offset(0, 13 * 12));
    await tester.pumpAndSettle();
    expect(find.text('Back to now'), findsOneWidget);
    final before = tester.getTopLeft(text('line 40')).dy;
    screen.add(full(2, firstLine: 50, lines: 7));
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(text('line 40')).dy, before);

    await tester.tap(find.text('Back to now'));
    await tester.pump();
    await tester.pump();
    expect(tester.getBottomLeft(text('row 4 of 2')).dy, 130);
    expect(find.text('Back to now'), findsNothing);
  });

  testWidgets('remembers only so many widths', (tester) async {
    final font = TerminalFont(11);
    for (var i = 0; i <= TerminalFont.mostSpaces; i++) {
      font.spaceAfter(0x20000 + i, 1, bold: false);
    }
    expect(font.spaceCount, 1);
  });

  testWidgets('says where lines are missing', (tester) async {
    screen
      ..add(full(1, lines: 1))
      ..add(full(2, firstLine: 9, lines: 1));
    await show(tester);
    expect(find.text('Lines are missing here'), findsOneWidget);
  });

  testWidgets('copies plain text, a line for each row', (tester) async {
    screen.add(full(1));
    await show(tester);
    final start = tester.getTopLeft(text('row 1 of 1')) + const Offset(1, 5);
    final gesture = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(
      tester.getTopLeft(text('row 3 of 1')) + Offset(font.width * 5, 5),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(selected, 'row 1 of 1\nrow 2 of 1\nrow 3');
  });

  testWidgets('offers nothing that gives the text to other apps', (
    tester,
  ) async {
    screen.add(full(1));
    await show(tester);
    // The text can be marked one frame after it is there.
    await tester.pump();
    await tester.longPressAt(
      tester.getTopLeft(text('row 1 of 1')) + const Offset(5, 5),
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Search Web'), findsNothing);
    final buttons = tester.widgetList(
      find.byType(TextSelectionToolbarTextButton),
    );
    expect(buttons.length, lessThanOrEqualTo(2));
  });

  test('every character stands in its own column', () {
    double widthOf(TerminalRun run) {
      final painter = TextPainter(
        text: TextSpan(
          style: TerminalFont.style(font.size),
          children: spanOf([run], font).children!
            ..removeWhere((one) => (one as TextSpan).text == '\n'),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return painter.width;
    }

    TerminalRun other(String text, int columns, {bool wide = false}) =>
        TerminalRun(
          text: text,
          columns: columns,
          isWide: wide,
          isMarked: false,
          color: 0xffffff,
          behind: 0,
          bold: true,
          underlined: true,
        );
    for (final (run, columns) in [
      (other('abc', 3), 3),
      (other('a─│é', 4), 4),
      (other('漢字', 4, wide: true), 4),
    ]) {
      expect(
        widthOf(run),
        moreOrLessEquals(columns * font.width, epsilon: 0.1),
      );
    }
  });
}
