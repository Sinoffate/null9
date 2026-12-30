import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/message_body/message_controller.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/times/moment.dart';
import 'package:null9/times/moment_sign.dart';

import '../permissions/open_app.dart';

/// So far away that no test runs next to it.
final _moment = DateTime(2019, 3, 3, 20).toUtc();
const _shown = '3 March 2019, 8:00 PM';

void main() {
  late OpenApp opened;
  setUp(() => opened = OpenApp()..settings.isTestVersion = true);

  Future<void> open(WidgetTester tester, {bool tries = true}) async {
    await opened.open(tester);
    opened.settings.triesLater = tries;
    await tester.pumpAndSettle();
  }

  final box = find.byType(EditableText);
  MessageController controller(WidgetTester tester) =>
      tester.widget<EditableText>(box).controller as MessageController;

  Future<void> write(WidgetTester tester, String text) async {
    await tester.tap(box);
    await tester.enterText(box, text);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testDesktop('a message shows its time only with the switch', (tester) async {
    opened.api.post('netcode', 'It was ${writeMoment(_moment)}!', by: 'tess');
    await open(tester, tries: false);
    expect(find.byType(MomentSign), findsNothing);
    expect(
      find.textContaining('It was ${momentWords(_moment)}!'),
      findsOneWidget,
    );

    opened.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(find.text(_shown), findsOneWidget);
    expect(find.textContaining('years ago'), findsOneWidget);
    expect(find.textContaining('UTC'), findsNothing);
  });

  testDesktop('a screen reader hears the time in the sentence', (tester) async {
    final handle = tester.ensureSemantics();
    opened.api.post('netcode', 'It was ${writeMoment(_moment)}', by: 'tess');
    await open(tester);
    expect(
      find.bySemanticsLabel(RegExp(r'Sunday, 3 March, 8:00 PM, \d+ years ago')),
      findsOneWidget,
    );
    handle.dispose();
  });

  testDesktop('the menu of a message copies its time', (tester) async {
    opened.api.post('netcode', writeMoment(_moment), by: 'tess');
    await open(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(MessageTile),
        matching: find.byTooltip('Message options'),
      ),
    );
    await tapOn(tester, find.text('Copy the time'));
    // With its zone, for whoever gets it.
    expect(copied, writeMoment(_moment));
  });

  testDesktop('the plus menu adds a time', (tester) async {
    await open(tester);
    await write(tester, 'Free on ');
    await tapOn(tester, find.byTooltip('Add to the message'));
    await tapOn(tester, find.text('Add a time'));
    await tapOn(tester, find.text('Tomorrow'));
    await tester.enterText(field('Time'), 'soon');
    await tester.pumpAndSettle();
    expect(find.text('Write a time, such as 6:00 PM.'), findsOneWidget);
    expect(isEnabled(tester, 'Add it'), isFalse);

    await tester.enterText(field('Time'), '6:15 pm');
    await tester.pumpAndSettle();
    expect(find.textContaining('6:15 PM'), findsWidgets);
    await tapOn(tester, find.text('Add it'));
    final now = DateTime.now();
    final chosen = DateTime(now.year, now.month, now.day + 1, 18, 15);
    expect(controller(tester).text, 'Free on ${writeMoment(chosen)} ');

    await press(tester, LogicalKeyboardKey.enter);
    expect(opened.api.posted.last.body, 'Free on ${writeMoment(chosen)}');
  });

  testDesktop('one Backspace takes a whole time out', (tester) async {
    await open(tester);
    final time = writeMoment(_moment);
    await write(tester, 'a $time b');
    final text = controller(tester);
    expect(find.text(_shown), findsOneWidget);
    // As the system does it: one character less.
    void typed(String now, int cursor) =>
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: now,
            selection: TextSelection.collapsed(offset: cursor),
          ),
        );
    final end = 2 + time.length;
    text.selection = TextSelection.collapsed(offset: end);
    await tester.pump();
    typed('a ${time.substring(0, time.length - 1)} b', end - 1);
    await tester.pumpAndSettle();
    expect(text.text, 'a  b');
    expect(text.selection.baseOffset, 2);

    // The same with Delete in front of it, and with two times next to each other.
    final other = writeMoment(_moment.add(const Duration(hours: 1)));
    text.value = TextEditingValue(
      text: '$time$other',
      selection: const TextSelection.collapsed(offset: 0),
    );
    await tester.pump();
    typed('${time.substring(1)}$other', 0);
    await tester.pumpAndSettle();
    expect(text.text, other);

    // Taking out a whole one leaves the other as it is.
    text.value = TextEditingValue(
      text: '$time$other',
      selection: TextSelection(baseOffset: 0, extentOffset: time.length),
    );
    await tester.pump();
    typed(other, 0);
    await tester.pumpAndSettle();
    expect(text.text, other);
  });

  testDesktop('the cursor goes past a time', (tester) async {
    await open(tester);
    final time = writeMoment(_moment);
    await write(tester, 'a $time b');
    final text = controller(tester);
    final end = 2 + time.length;
    text.selection = const TextSelection.collapsed(offset: 2);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(text.selection, TextSelection.collapsed(offset: end));
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(text.selection, const TextSelection.collapsed(offset: 2));

    text.selection = const TextSelection(baseOffset: 0, extentOffset: 9);
    expect(text.selection, TextSelection(baseOffset: 0, extentOffset: end));
    text.selection = TextSelection(baseOffset: 9, extentOffset: end + 1);
    expect(text.selection, TextSelection(baseOffset: 2, extentOffset: end + 1));
  });

  testDesktop('a press on a time in the box changes it', (tester) async {
    await open(tester);
    await write(tester, 'a ${writeMoment(_moment)} b');
    await tapOn(tester, find.text(_shown));
    expect(find.text('Change the time'), findsOneWidget);
    expect(find.text('March 2019'), findsOneWidget);
    await tapOn(tester, find.text('5'));
    await tester.enterText(field('Time'), '21:00');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      controller(tester).text,
      'a ${writeMoment(DateTime(2019, 3, 5, 21))} b',
    );
  });

  testDesktop('copying part of a message keeps its time in the line', (
    tester,
  ) async {
    opened.api.post(
      'netcode',
      'It was ${writeMoment(_moment)} then',
      by: 'tess',
    );
    await open(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final from =
        tester.getTopLeft(find.byType(MomentSign)) - const Offset(28, -12);
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(
      tester.getTopRight(find.byType(MomentSign)) + const Offset(200, 12),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pumpAndSettle();
    expect(copied, endsWith('s $_shown then'));
  });

  testWidgets('on a phone, a press shows the full date', (tester) async {
    opened.api.post('netcode', writeMoment(_moment), by: 'tess');
    await opened.open(tester, size: phone);
    opened.settings.triesLater = true;
    await tester.pumpAndSettle();
    if (find.text(_shown).evaluate().isEmpty) {
      await tapOn(tester, find.text('netcode').first);
    }
    await tapOn(tester, find.text(_shown));
    expect(find.text('Sunday, 3 March 2019, 8:00 PM'), findsOneWidget);
    expect(find.textContaining('In your time zone.'), findsOneWidget);
  });

  testDesktop('/time adds the next such time, and does not send it', (
    tester,
  ) async {
    await open(tester);
    await write(tester, '/time 18:00');
    await press(tester, LogicalKeyboardKey.enter);
    final expected = nextAt('18:00', DateTime.now())!;
    expect(controller(tester).text, '${writeMoment(expected)} ');
    expect(find.byType(MomentSign), findsOneWidget);
    expect(opened.api.posted, isEmpty);
  });

  testDesktop('without the switch, /time is a message', (tester) async {
    await open(tester, tries: false);
    expect(find.byTooltip('Add to the message'), findsNothing);
    await write(tester, '/time 18:00');
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('/time 18:00'), findsOneWidget);
  });
}
