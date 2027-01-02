import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/short_commands/short_commands.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../direct/direct_app.dart';

const _rules = 'Be kind.\n2\n3\n4\n5\n6\n7\n8\n9\nNo spoilers.';

void main() {
  late OpenApp it;
  late ShortCommands commands;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    commands = ShortCommands(it.settings)
      ..save(const ShortCommand('rules', _rules))
      ..save(const ShortCommand('hi', 'Hello {cursor}, welcome!'));
  });

  final box = find.widgetWithText(TextField, 'Message netcode');
  Finder list() => find.bySemanticsLabel('Your short commands');
  TextEditingValue valueOf(WidgetTester tester, [Finder? field]) =>
      tester.widget<TextField>(field ?? box).controller!.value;

  Future<void> type(WidgetTester tester, String text, [Finder? field]) async {
    await tester.enterText(field ?? box, text);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  group('in the message box', () {
    testDesktop('a text of ten lines takes the place of its word', (
      tester,
    ) async {
      await it.open(tester);
      await type(tester, '/rules');
      expect(find.text('/rules'), findsNWidgets(2));
      await press(tester, LogicalKeyboardKey.enter);
      expect(valueOf(tester).text, _rules);
      expect(valueOf(tester).selection.baseOffset, _rules.length);
      expect(it.api.posted, isEmpty);

      await press(tester, LogicalKeyboardKey.enter);
      expect(it.api.posted.single.body, _rules);
    });

    testDesktop('a slash alone shows all, and arrows choose', (tester) async {
      await it.open(tester);
      await type(tester, '/');
      expect(find.text('/hi'), findsOneWidget);
      expect(find.text('Hello , welcome!'), findsOneWidget);
      expect(find.text('/rules'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.tab);
      expect(valueOf(tester).text, _rules);
    });

    testWidgets('on Android, a press puts the cursor at its mark', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      await type(tester, '/H');
      expect(list(), findsOneWidget);
      await tapOn(tester, find.text('/hi'));
      expect(valueOf(tester).text, 'Hello , welcome!');
      expect(
        valueOf(tester).selection,
        const TextSelection.collapsed(offset: 6),
      );
      // What the keyboard on the screen types next lands there.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Hello Mako, welcome!',
          selection: TextSelection.collapsed(offset: 10),
        ),
      );
      await tester.pumpAndSettle();
      expect(list(), findsNothing);
      expect(it.api.posted, isEmpty);
      await tapOn(tester, find.byTooltip('Send'));
      expect(it.api.posted.single.body, 'Hello Mako, welcome!');
    });

    testDesktop('what stood there already stays', (tester) async {
      await it.open(tester);
      await type(tester, 'see you');
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '/hi see you',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      expect(valueOf(tester).text, 'Hello , welcome! see you');
      expect(valueOf(tester).selection.baseOffset, 6);
    });

    testDesktop('a text that begins with a slash can be sent', (tester) async {
      commands.save(const ShortCommand('shrug', '/shrug'));
      await it.open(tester);
      await type(tester, '/sh');
      await press(tester, LogicalKeyboardKey.enter);
      expect(valueOf(tester).text, '/shrug');
      await press(tester, LogicalKeyboardKey.enter);
      expect(it.api.posted.single.body, '/shrug');
    });

    testDesktop('Escape closes the list, and other slashes open none', (
      tester,
    ) async {
      await it.open(tester);
      await type(tester, '/ru');
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('/rules'), findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(it.api.posted.single.body, '/ru');
      for (final text in ['and /ru', '/ru ', '/etc']) {
        await type(tester, text);
        expect(find.text('/rules'), findsNothing, reason: text);
      }
    });

    testDesktop('without the switch there is none', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await type(tester, '/rules');
      await press(tester, LogicalKeyboardKey.enter);
      expect(it.api.posted.single.body, '/rules');
    });

    testDesktop('they work in a private conversation', (tester) async {
      it = await openDirect(
        tester,
        chats: (direct) => [
          FakeChat(direct: direct, id: 'c1', others: [tess]),
        ],
        before: (it) {
          it.settings.triesLater = true;
          ShortCommands(it.settings)
              .save(const ShortCommand('hi', 'Hello {cursor}!'));
        },
      );
      await tapOn(tester, inList('Tess'));
      await type(tester, '/hi', composer('Tess'));
      await press(tester, LogicalKeyboardKey.enter);
      expect(valueOf(tester, composer('Tess')).text, 'Hello !');
    });
  });

  group('in the command line', () {
    final line = find.byType(EditableText);
    TextEditingValue written(WidgetTester tester) =>
        tester.widget<EditableText>(line).controller.value;
    setUp(() => it.settings.interface = commandLineInterface.id);

    testDesktop('they stand below those of Null9', (tester) async {
      await it.open(tester);
      await type(tester, '/h', line);
      await press(tester, LogicalKeyboardKey.enter);
      expect(written(tester).text, 'Hello , welcome!');
      expect(written(tester).selection.baseOffset, 6);
      expect(it.api.posted, isEmpty);
    });

    testDesktop("Null9's own command wins, and yours has a mark", (
      tester,
    ) async {
      commands.save(const ShortCommand('search', 'We need players'));
      await it.open(tester);
      await type(tester, '/search', line);
      expect(find.text('Search for a message'), findsOneWidget);
      expect(find.text('We need players. Needs a new word'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);
      expect(written(tester).text, 'We need players');
    });

    testDesktop('what was begun in the channel stays below the text', (
      tester,
    ) async {
      await it.open(tester);
      await type(tester, 'half a thought', line);
      await type(tester, '/hi', line);
      await press(tester, LogicalKeyboardKey.tab);
      expect(written(tester).text, 'Hello , welcome!\nhalf a thought');
    });

    testDesktop('a text that begins with a slash is a message', (tester) async {
      commands.save(const ShortCommand('flip', '/o/'));
      await it.open(tester);
      await type(tester, '/flip', line);
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.enter);
      expect(it.api.posted.single.body, '/o/');
    });

    testDesktop('says that nothing fits after one', (tester) async {
      await it.open(tester);
      await type(tester, '/hi there', line);
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.textContaining('Nothing fits "there"'), findsOneWidget);
    });
  });

  group('in the settings', () {
    Future<void> openPage(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings').first);
      await tapOn(tester, settingsPage('Short commands'));
    }

    final word = field('The word');
    final text = find.descendant(
      of: find.widgetWithText(TextField, 'What goes into the message box'),
      matching: find.byType(EditableText),
    );

    testDesktop('a new one can be made, changed and deleted', (tester) async {
      await openPage(tester);
      await tapOn(tester, find.text('New short command'));
      expect(isEnabled(tester, 'Save'), isFalse);
      await type(tester, '/FAQ', word);
      await type(tester, 'Ask me', text);
      await tapOn(tester, find.text('Put the cursor here'));
      await tapOn(tester, find.text('Save'));
      expect(commands.called('faq').single.text, 'Ask me{cursor}');

      await tapOn(tester, find.byTooltip('Change /faq'));
      await type(tester, 'help', word);
      await tapOn(tester, find.text('Save'));
      expect(
        [for (final one in commands.all) one.word],
        ['help', 'hi', 'rules'],
      );

      await tapOn(tester, find.byTooltip('Delete /help'));
      expect(commands.called('help'), isEmpty);
      expect(find.text('/help'), findsNothing);
      await tapOn(tester, find.text('Undo'));
      expect(commands.called('help').single.text, 'Ask me{cursor}');
    });

    testDesktop('it says who can read them', (tester) async {
      await openPage(tester);
      final shared = find.textContaining('whoever runs the server could read');
      expect(shared, findsOneWidget);
      await tapOn(tester, find.text('New short command'));
      expect(shared, findsNWidgets(2), reason: 'the window says so too');
      await tapOn(tester, find.text('Cancel'));

      it.settings.sharesSettings = false;
      await tester.pumpAndSettle();
      expect(shared, findsNothing);
      expect(
        find.text('They are on this device only. Keep no passwords here.'),
        findsOneWidget,
      );
    });

    testDesktop('one from before they were shared says so', (tester) async {
      const old = ShortCommand('old', 'From before', isHereOnly: true);
      commands.save(old);
      await openPage(tester);
      final mark = find.textContaining('change it and save');
      expect(mark, findsOneWidget);
      await tapOn(tester, find.byTooltip('Change /old'));
      await tapOn(tester, find.text('Save'));
      expect(mark, findsNothing);
      expect(commands.called('old').single.isHereOnly, isFalse);
    });

    testDesktop('the mark for the cursor moves, so there is one', (
      tester,
    ) async {
      await openPage(tester);
      await tapOn(tester, find.byTooltip('Change /hi'));
      await tester.showKeyboard(text);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Hello {cursor}, welcome!',
          selection: TextSelection.collapsed(offset: 0),
        ),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Put the cursor here'));
      await tapOn(tester, find.text('Save'));
      expect(commands.called('hi').single.text, '{cursor}Hello , welcome!');
    });

    testDesktop('says why something cannot be saved', (tester) async {
      await openPage(tester);
      await tapOn(tester, find.text('New short command'));
      await type(tester, 'x', text);
      for (final (typed, problem) in [
        ('mute', 'Null9 uses /mute. Take another word.'),
        ('rules', 'You have /rules already.'),
      ]) {
        await type(tester, typed, word);
        expect(find.text(problem), findsOneWidget);
        expect(isEnabled(tester, 'Save'), isFalse);
      }
      await type(tester, 'long', word);
      await type(tester, 'x' * 8003, text);
      expect(find.text('3 characters too long for a message.'), findsOneWidget);
      expect(isEnabled(tester, 'Save'), isFalse);
    });

    testDesktop('a word that Null9 uses by now has a mark', (tester) async {
      commands.save(const ShortCommand('mute', 'Please mute yourselves.'));
      await openPage(tester);
      expect(find.textContaining('Needs a new word'), findsOneWidget);
    });

    testDesktop('says how many there are, and when it is full', (tester) async {
      await openPage(tester);
      // All of them fit.
      tester.view.physicalSize = const Size(1440, 4000);
      expect(find.text('2 of 50'), findsOneWidget);
      for (var i = 2; i < 49; i++) {
        commands.save(ShortCommand('w$i', 'x'));
      }
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'New short command'), isTrue);
      expect(find.text('Delete one first.'), findsNothing);
      commands.save(const ShortCommand('w49', 'x'));
      await tester.pumpAndSettle();
      expect(find.text('50 of 50'), findsOneWidget);
      expect(find.text('Delete one first.'), findsOneWidget);
      expect(isEnabled(tester, 'New short command'), isFalse);
    });

    testDesktop('the list in the message box leads there', (tester) async {
      await it.open(tester);
      await type(tester, '/');
      await tapOn(tester, find.text('Change them'));
      expect(find.byTooltip('Change /hi'), findsOneWidget);
    });

    testDesktop('streamer mode covers the texts', (tester) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await it.open(tester);
      await type(tester, '/h');
      expect(find.text('/hi'), findsOneWidget);
      expect(find.text('Hello , welcome!'), findsNothing);
      await tapOn(tester, find.text('Change them'));
      expect(find.text('/hi'), findsNothing);
      await tapOn(tester, find.text('Show anyway'));
      expect(find.text('Hello , welcome!'), findsOneWidget);
    });

    testDesktop('the page is not there without the switch', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings').first);
      expect(find.widgetWithText(ListButton, 'Short commands'), findsNothing);
    });

    testWidgets('it fits a phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: phone);
      await tapOn(tester, find.byTooltip('Null9 settings').first);
      for (final next in [
        settingsPage('Short commands'),
        find.byTooltip('Change /hi'),
      ]) {
        await tester.scrollUntilVisible(
          next,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tapOn(tester, next);
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('in the menu of a message', () {
    Future<void> openMenu(WidgetTester tester, String body) => tapOn(
      tester,
      find.descendant(
        of: find.ancestor(
          of: find.textContaining(body, findRichText: true),
          matching: find.byType(MessageTile),
        ),
        matching: find.byTooltip('Message options'),
      ),
    );

    testDesktop('your own message can become one', (tester) async {
      it.api.post('netcode', 'Ask <@mako> first', by: 'ann');
      await it.open(tester);
      await openMenu(tester, 'first');
      await tapOn(tester, find.text('Keep'));
      await tapOn(tester, find.text('Save as a short command'));
      await type(tester, 'ask', field('The word'));
      await tapOn(tester, find.text('Save'));
      expect(commands.called('ask').single.text, 'Ask @mako first');
    });

    testDesktop('that of someone else cannot', (tester) async {
      it.api.post('netcode', 'Ask first', by: 'tess');
      await it.open(tester);
      await openMenu(tester, 'first');
      expect(find.text('Keep'), findsNothing);
      expect(find.text('Save as a short command'), findsNothing);
    });
  });
}
