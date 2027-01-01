import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/message_body/table_view.dart';

import '../permissions/open_app.dart';

const _pasted = 'Name\tPoints\nMako\t1,280\nTess\t1,105\n';
const _lines = '| Name | Points |\n| Mako | 1,280 |\n| Tess | 1,105 |';

String _rows(int count, {int columns = 2}) => [
  for (var row = 0; row <= count; row++)
    [for (var column = 0; column < columns; column++) 'r$row'].join('\t'),
].join('\n');

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.api.serverList = [serverWith(maxFileBytes: 100000)];
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  List<OutgoingFile> files() => it.session.timeline!.draftFiles.value;
  String written(WidgetTester tester) => tester
      .widget<EditableText>(find.byType(EditableText).last)
      .controller
      .text;

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  late List<String> copied;

  /// Pastes as a person does, with the keyboard.
  Future<void> paste(WidgetTester tester, String text) async {
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return switch (call.method) {
          'Clipboard.getData' => {'text': text},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        };
      },
    );
    await press(tester, LogicalKeyboardKey.keyV);
  }

  Future<void> send(WidgetTester tester) async {
    await tapOn(tester, find.byType(TextField).last);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  testDesktop('pasted rows go with the message as a table', (tester) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), 'From last night. ');
    await paste(tester, _pasted);
    expect(written(tester), 'From last night. ');
    expect(find.text('A table with 2 columns and 2 rows'), findsOneWidget);
    expect(find.byType(TableView), findsOneWidget);
    await send(tester);
    expect(it.api.posted.single.body, 'From last night.\n$_lines');
    expect(it.api.posted.single.files, isEmpty);
    expect(files(), isEmpty);
    expect(find.byType(TableView), findsOneWidget);
  });

  testDesktop('shows before it is sent what the others will see', (
    tester,
  ) async {
    await it.open(tester);
    await paste(tester, 'Place\tNote\n\\\\server\\share\t*new*\n');
    expect(find.text(r'\\server\share'), findsOneWidget);
    expect(find.text('new'), findsOneWidget);
    await send(tester);
    expect(find.text(r'\\server\share', findRichText: true), findsOneWidget);
    expect(find.text('new', findRichText: true), findsOneWidget);
  });

  testDesktop('a table can go alone, and two together', (tester) async {
    await it.open(tester);
    await paste(tester, _pasted);
    await paste(tester, 'a\tb\nc\td');
    await send(tester);
    // The two would be one without a line between them.
    expect(it.api.posted.single.body, '$_lines\n\n| a | b |\n| c | d |');
    expect(find.byType(TableView), findsNWidgets(2));
  });

  testDesktop('one press makes it text, and another one a table', (
    tester,
  ) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), 'Look: ');
    await paste(tester, _pasted);
    await tapOn(tester, find.text('Keep it as text'));
    expect(written(tester), 'Look: $_pasted');
    expect(files(), isEmpty);
    expect(find.text('Pasted as text'), findsOneWidget);
    await tapOn(tester, find.text('Make it a table'));
    expect(written(tester), 'Look: ');
    expect(files().single.table!.inMessage, _lines);

    await tapOn(tester, find.text('Keep it as text'));
    await tester.enterText(find.byType(TextField), 'Look: $_pasted!');
    await tester.pumpAndSettle();
    expect(find.text('Make it a table'), findsNothing);
  });

  testDesktop('the cross takes it out', (tester) async {
    await it.open(tester);
    await paste(tester, _pasted);
    await tapOn(tester, find.byTooltip('Remove the table'));
    expect(files(), isEmpty);
    expect(written(tester), isEmpty);
  });

  testDesktop('needs no right to attach files', (tester) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: {'view_channel', 'send_messages'},
        maxFileBytes: 100000,
      ),
    ];
    await it.open(tester);
    await paste(tester, _pasted);
    await send(tester);
    expect(it.api.posted.single.body, _lines);
    // A larger one would.
    await paste(tester, _rows(51));
    expect(files(), isEmpty);
    expect(written(tester), _rows(51));
  });

  testDesktop('code stays text', (tester) async {
    await it.open(tester);
    await paste(tester, '\tif (a)\n\t  b();');
    expect(written(tester), '\tif (a)\n\t  b();');
    await tester.enterText(find.byType(TextField), '```\n');
    await paste(tester, _pasted);
    expect(written(tester), '```\n$_pasted');
    expect(files(), isEmpty);
  });

  testDesktop('says that typed lines become a table', (tester) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), '| Name | Points |');
    await tester.pumpAndSettle();
    expect(find.text('This becomes a table'), findsNothing);
    await tester.enterText(find.byType(TextField), _lines);
    await tester.pumpAndSettle();
    expect(find.text('This becomes a table'), findsOneWidget);
  });

  testDesktop('one that is too large goes as a file', (tester) async {
    await it.open(tester);
    await paste(tester, _rows(50));
    expect(files().single.table!.inMessage, isNotNull);
    await tapOn(tester, find.byTooltip('Remove the table'));
    await tapOn(tester, find.byType(TextField));
    await paste(tester, _rows(120));
    expect(find.text('120 rows are too many for a message'), findsOneWidget);
    expect(find.text('It goes along as table.csv.'), findsOneWidget);
    await send(tester);
    expect(it.api.posted.single.files.single.name, 'table.csv');
    expect(it.api.posted.single.body, isEmpty);
  });

  testDesktop('one that is too large can be cut or stay text', (tester) async {
    await it.open(tester);
    await paste(tester, _rows(60, columns: 13));
    expect(
      find.text('60 rows and 13 columns are too many for a message'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Cut it to 50 rows and 12 columns'));
    expect(find.text('A table with 12 columns and 50 rows'), findsOneWidget);
    await tapOn(tester, find.text('Keep it as text'));
    expect(written(tester), _rows(60, columns: 13));
  });

  testDesktop('one with too many letters goes as a file', (tester) async {
    await it.open(tester);
    await paste(tester, 'a\tb\n${'x' * 7990}\td');
    expect(find.text('This table is too long for a message'), findsOneWidget);
    expect(find.textContaining('Cut it'), findsNothing);
  });

  testDesktop('counts for the length of the message', (tester) async {
    await it.open(tester);
    await paste(tester, 'a\tb\n${'x' * 7900}\td');
    expect(files().single.table!.inMessage, isNotNull);
    await tester.enterText(find.byType(TextField).last, 'y' * 100);
    await tester.pumpAndSettle();
    expect(find.textContaining('characters too long'), findsOneWidget);
    await send(tester);
    expect(it.api.posted, isEmpty);
  });

  testDesktop('stays text without the switch', (tester) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await paste(tester, _pasted);
    expect(written(tester), _pasted);
    await tester.enterText(find.byType(TextField), _lines);
    await tester.pumpAndSettle();
    expect(find.text('This becomes a table'), findsNothing);
  });

  testDesktop('the menu of a message copies it', (tester) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), 'Look\n$_lines');
    await send(tester);
    await paste(tester, '');
    await tapOn(tester, find.byTooltip('Message options').last);
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Copy as a table'));
    expect(copied, ['Name\tPoints\nMako\t1,280\nTess\t1,105']);
    expect(find.text('The table is copied.'), findsOneWidget);
  });

  testDesktop('the command line takes it too', (tester) async {
    it.settings.interface = 'command_line';
    await it.open(tester);
    await paste(tester, _pasted);
    expect(find.text('A table with 2 columns and 2 rows'), findsOneWidget);
    await send(tester);
    expect(it.api.posted.single.body, _lines);
  });

  testWidgets('a finger held on a heading selects its words', (tester) async {
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('netcode').first);
    await tester.enterText(find.byType(TextField), _lines);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.send_outlined).last);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Points', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsOneWidget);
    expect(find.textContaining('Sort by', findRichText: true), findsNothing);
  });

  testWidgets('has room on a phone with large text', (tester) async {
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('netcode').first);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.enterText(find.byType(TextField), _rows(9, columns: 9));
    await tester.pumpAndSettle();
    expect(files(), hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
