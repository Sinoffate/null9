import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/resting_cursor.dart';

import '../permissions/open_app.dart';

void main() {
  final field = find.byType(EditableText);

  /// Whether the cursor was visible, twice a second.
  Future<List<bool>> watch(WidgetTester tester) async {
    final seen = <bool>[];
    for (var n = 0; n < 6; n++) {
      await tester.pump(const Duration(milliseconds: 500));
      seen.add(tester.state<EditableTextState>(field).cursorCurrentlyVisible);
    }
    return seen;
  }

  Future<void> expectBlinking(WidgetTester tester) async =>
      expect(await watch(tester), containsAll([true, false]));

  Future<void> expectResting(WidgetTester tester) async {
    expect(await watch(tester), everyElement(isTrue));
    expect(tester.binding.hasScheduledFrame, isFalse);
  }

  Future<void> rest(WidgetTester tester) async {
    await tester.pump(RestingCursor.after);
    await tester.pumpAndSettle();
  }

  late FocusNode focus;
  Future<void> open(WidgetTester tester) async {
    focus = FocusNode();
    final text = TextEditingController(text: 'Hello');
    addTearDown(focus.dispose);
    addTearDown(text.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RestingCursor(
            controller: text,
            focusNode: focus,
            child: TextField(controller: text, focusNode: focus),
          ),
        ),
      ),
    );
    await tester.showKeyboard(field);
    await tester.pump();
  }

  testWidgets('blinks, and then stays', (tester) async {
    await open(tester);
    await expectBlinking(tester);
    await rest(tester);
    await expectResting(tester);
  });

  testWidgets('blinks for as long as someone types', (tester) async {
    await open(tester);
    for (var n = 0; n < 5; n++) {
      await tester.enterText(field, 'Hello $n');
      await tester.pump(const Duration(seconds: 6));
      await expectBlinking(tester);
    }
  });

  testWidgets('blinks again after typing, and after a press', (tester) async {
    await open(tester);
    await rest(tester);
    await expectResting(tester);
    await tester.enterText(field, 'Hello all');
    await expectBlinking(tester);

    await rest(tester);
    await tester.tapAt(tester.getTopRight(field) + const Offset(-5, 5));
    await expectBlinking(tester);
    await rest(tester);
    await expectResting(tester);
    // The cursor stays in the same place.
    await tester.tapAt(tester.getTopRight(field) + const Offset(-5, 5));
    await expectBlinking(tester);
  });

  testWidgets('goes away with the keyboard, and comes back blinking', (
    tester,
  ) async {
    await open(tester);
    await rest(tester);
    focus.unfocus();
    await tester.pump();
    expect(await watch(tester), everyElement(isFalse));
    await rest(tester);
    expect(await watch(tester), everyElement(isFalse));
    focus.requestFocus();
    await tester.pump();
    await expectBlinking(tester);
    // It would stop every other cursor from blinking.
    expect(EditableText.debugDeterministicCursor, isFalse);
  });

  testDesktop('the box for messages comes to rest', (tester) async {
    await OpenApp().open(tester);
    await expectBlinking(tester);
    await rest(tester);
    await expectResting(tester);
  });
}
