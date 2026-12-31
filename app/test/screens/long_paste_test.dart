import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/files/outgoing_file.dart';

import '../permissions/open_app.dart';

final _long = [for (var line = 1; line <= 30; line++) 'entry $line'].join('\n');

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

  /// Pastes as a person does, with the keyboard.
  Future<void> paste(WidgetTester tester, String text) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' => {'text': text},
        'Clipboard.hasStrings' => {'value': true},
        _ => null,
      },
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testDesktop('a long paste goes with the message as a file', (tester) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), 'Look: ');
    await paste(tester, _long);
    expect(written(tester), 'Look: ');
    expect(find.textContaining('paste.txt, '), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(it.api.posted.single.body, 'Look:');
    expect(it.api.posted.single.files.single.name, 'paste.txt');
  });

  testDesktop('one press makes it text again', (tester) async {
    await it.open(tester);
    await tester.enterText(find.byType(TextField), 'Look: ');
    await paste(tester, _long);
    await tapOn(tester, find.text('Keep it as text'));
    expect(written(tester), 'Look: $_long');
    expect(files(), isEmpty);
  });

  testDesktop('it stays a file if it does not fit into a message', (
    tester,
  ) async {
    await it.open(tester);
    await paste(tester, 'x' * 8001);
    expect(files(), hasLength(1));
    expect(find.text('Keep it as text'), findsNothing);
    await tapOn(tester, find.byTooltip('Remove paste.txt'));
    expect(files(), isEmpty);
  });

  testDesktop('the file can have another name', (tester) async {
    await it.open(tester);
    await paste(tester, _long);
    await tapOn(tester, find.text('Rename'));
    await tester.enterText(find.byType(TextField).last, 'logs/server.log');
    await tapOn(tester, find.widgetWithText(FilledButton, 'Rename'));
    expect(files().single.name, 'server.log');
    expect(files().single.pastedText, _long);
  });

  testDesktop('short text stays text', (tester) async {
    await it.open(tester);
    await paste(tester, 'a\nb');
    expect(written(tester), 'a\nb');
    expect(files(), isEmpty);
  });

  testDesktop('it stays text without the switch', (tester) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await paste(tester, _long);
    expect(written(tester), _long);
    expect(files(), isEmpty);
  });

  testDesktop('it stays text for who may not attach files', (tester) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: {'view_channel', 'send_messages'},
        maxFileBytes: 100000,
      ),
    ];
    await it.open(tester);
    await paste(tester, 'x' * 8010);
    expect(written(tester), 'x' * 8010);
    expect(find.text('10 characters too long to send.'), findsOneWidget);
    expect(files(), isEmpty);
  });

  testDesktop('it stays text if the file would be too large', (tester) async {
    it.api.serverList = [serverWith(maxFileBytes: 1000)];
    await it.open(tester);
    await paste(tester, 'x' * 3000);
    expect(written(tester), 'x' * 3000);
    expect(files(), isEmpty);
  });

  testDesktop('the command line takes it too', (tester) async {
    it.settings.interface = 'command_line';
    await it.open(tester);
    await paste(tester, _long);
    expect(files(), hasLength(1));
    await tapOn(tester, find.text('Keep it as text'));
    expect(written(tester), _long);
  });

  group('a link to a line', () {
    Message message(
      String id,
      String body, {
      List<SharedFile> files = const [],
    }) => Message(
      id: id,
      channelId: 'netcode',
      seq: int.parse(id.substring(1)),
      authorId: 'tess',
      authorName: 'Tess',
      body: body,
      nonce: id,
      createdAt: DateTime(2026, 12, 31, 12),
      files: files,
    );
    final log = utf8.encode(
      [for (var line = 1; line <= 3000; line++) 'entry $line'].join('\n'),
    );
    final withFile = message(
      'm1',
      'It crashed',
      files: [SharedFile(id: 'f1', name: 'game.log', size: log.length)],
    );
    Finder shown(String text) => find.descendant(
      of: find.byType(Dialog),
      matching: find.text(text, findRichText: true),
    );

    testDesktop('opens the file there', (tester) async {
      it.api.contents['f1'] = log;
      it.api.posted.addAll([
        withFile,
        message('m2', 'See null9://voice.example.org/message/m1/f1#L1204'),
      ]);
      await it.open(tester);
      expect(find.textContaining('null9://', findRichText: true), findsNothing);
      await tester.tapOnText(
        find.textRange.ofSubstring('Line 1,204 of a file'),
      );
      await tester.pumpAndSettle();
      expect(shown('entry 1204'), findsOneWidget);
      expect(shown('entry 1'), findsNothing);
    });

    testDesktop('shows no invites in the file in streamer mode', (
      tester,
    ) async {
      const invite = 'voice.example.org#abcdefghijklmnopq';
      it.settings.setChoice('streamer.use', 'always');
      it.api.contents['f1'] = utf8.encode('join $invite');
      it.api.posted.add(withFile);
      await it.open(tester);
      expect(find.text('join (invite hidden)'), findsOneWidget);
      await tapOn(tester, find.text('Open'));
      expect(shown('join (invite hidden)'), findsOneWidget);
      expect(find.textContaining(invite, findRichText: true), findsNothing);
      await tester.enterText(find.byType(TextField).last, 'abcdef');
      await tester.pumpAndSettle();
      expect(find.text('Not found'), findsOneWidget);
    });

    testDesktop('says when it leads nowhere', (tester) async {
      it.api.posted.addAll([
        withFile,
        message('m2', 'null9://other.example.org/message/m1/f1#L1'),
        message('m3', 'null9://voice.example.org/message/m1/f9#L2'),
        message('m4', 'null9://voice.example.org/chat/c1/m1/f1#L3'),
      ]);
      await it.open(tester);
      for (final (line, words) in [
        (1, 'That file is on another server.'),
        (2, 'That file is not there any more.'),
        (3, 'That private conversation is not on this device.'),
      ]) {
        await tester.tapOnText(
          find.textRange.ofSubstring('Line $line of a file'),
        );
        await tester.pumpAndSettle();
        expect(find.text(words), findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(TextField).last))
            .removeCurrentSnackBar();
        await tester.pumpAndSettle();
      }
      expect(find.byType(Dialog), findsNothing);
    });

    testDesktop('stays text without the switch', (tester) async {
      it.settings.triesLater = false;
      const link = 'null9://voice.example.org/message/m1/f1#L1204';
      it.api.posted.add(message('m2', link));
      await it.open(tester);
      expect(find.text(link, findRichText: true), findsOneWidget);
    });
  });
}
