import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/message_tile.dart';

import '../permissions/open_app.dart';
import 'fake_direct.dart';

export '../permissions/open_app.dart';
export 'fake_direct.dart';

/// The app of someone who tries what is coming, with private conversations.
Future<OpenApp> openDirect(
  WidgetTester tester, {
  List<FakeChat> Function(FakeDirect direct)? chats,
  Size size = desktop,
  void Function(OpenApp it)? before,
}) async {
  final it = OpenApp()..direct = FakeDirect();
  it.direct!.chats = chats?.call(it.direct!) ?? [];
  it.settings
    ..isTestVersion = true
    ..triesNext = true;
  before?.call(it);
  await it.open(tester, size: size);
  it.direct!.log.clear();
  return it;
}

/// The conversation with [name] in the list beside the channels.
Finder inList(String name) => find.descendant(
  of: find.byKey(const ValueKey('direct')),
  matching: find.text(name),
);

Finder composer(String name) => find.widgetWithText(TextField, 'Message $name');

/// Chooses [text] in the menu of the message with [body].
Future<void> chooseFor(WidgetTester tester, String body, String text) async {
  final row = find.ancestor(
    of: find.text(body, findRichText: true),
    matching: find.byType(MessageFrame),
  );
  await tapOn(
    tester,
    find.descendant(of: row, matching: find.byTooltip('Message options')),
  );
  await tapOn(tester, find.text(text));
}
