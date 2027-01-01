import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';

import 'direct_app.dart';

void main() {
  final log = utf8.encode(
    [for (var line = 1; line <= 3000; line++) 'entry $line'].join('\n'),
  );
  final file = SharedFile(id: 'f1', name: 'game.log', size: log.length);

  Future<(OpenApp, FakeChat)> openWith(
    WidgetTester tester, {
    DirectState state = DirectState.open,
  }) async {
    late FakeChat chat;
    final it = await openDirect(
      tester,
      chats: (direct) => [
        chat = FakeChat(
          id: 'c1',
          others: const [tess],
          direct: direct,
          state: state,
          entries: [
            DirectMessage(
              1,
              DateTime(2026, 12, 31),
              id: 'm1',
              authorId: 'tess',
              files: [file],
            ),
            if (state == DirectState.open)
              DirectMessage(
                2,
                DateTime(2026, 12, 31),
                id: 'm2',
                authorId: 'tess',
                body: 'null9://voice.example.org/chat/c1/m1/f1#L1204',
              ),
          ],
        ),
      ],
      before: (it) {
        it.settings.triesLater = true;
        it.direct!.contents['f1'] = log;
        it.api.serverList = [serverWith(maxFileBytes: 100000)];
      },
    );
    return (it, chat);
  }

  Finder shown(String text) => find.descendant(
    of: find.byType(Dialog),
    matching: find.text(text, findRichText: true),
  );

  testDesktop('a text file in a private message opens at a line', (
    tester,
  ) async {
    await openWith(tester);
    await tapOn(tester, inList('Tess'));
    expect(find.text('entry 10'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('Line 1,204 of a file'));
    await tester.pumpAndSettle();
    expect(shown('entry 1204'), findsOneWidget);

    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await tapOn(tester, find.text('Copy a link'));
    expect(copied, ['null9://voice.example.org/chat/c1/m1/f1#L1204']);
  });

  testDesktop('a long paste goes into a private message as a file', (
    tester,
  ) async {
    final (_, chat) = await openWith(tester);
    await tapOn(tester, inList('Tess'));
    await tester.enterText(composer('Tess'), 'x' * 2001);
    await tester.pumpAndSettle();
    expect(chat.draftFiles.value.single.name, 'paste.txt');
  });

  testDesktop('a table goes into a private message as its lines', (
    tester,
  ) async {
    final (_, chat) = await openWith(tester);
    await tapOn(tester, inList('Tess'));
    await tester.enterText(composer('Tess'), 'Name\tPoints\nMako\t5');
    await tester.pumpAndSettle();
    expect(find.text('A table with 2 columns and 1 row'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Send'));
    expect(chat.draftFiles.value, isEmpty);
    expect(chat.outgoing.single.body, '| Name | Points |\n| Mako | 5 |');
  });

  testDesktop('a link opens nothing from someone who is not accepted', (
    tester,
  ) async {
    final (it, _) = await openWith(tester, state: DirectState.request);
    it.api.posted.add(
      Message(
        id: 'm9',
        channelId: 'netcode',
        seq: 9,
        authorId: 'mako',
        authorName: 'Mako',
        body: 'null9://voice.example.org/chat/c1/m1/f1#L5',
        nonce: 'm9',
        createdAt: DateTime(2026, 12, 31),
      ),
    );
    await it.session.timeline!.load();
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('Line 5 of a file'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Tess wants to write to you'), findsOneWidget);
  });
}
