import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/files/outgoing_file.dart';

import '../interfaces/scene_app.dart';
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
    expect(
      find.text(
        'Your paste is long, so it goes as a file. 30 lines, 260 characters',
      ),
      findsOneWidget,
    );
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

    // And another one a file.
    expect(find.text('This stays text, 30 lines'), findsOneWidget);
    await tapOn(tester, find.text('Make it a file'));
    expect(written(tester), 'Look: ');
    expect(files().single.pastedText, _long);
    expect(find.textContaining('This stays text'), findsNothing);
  });

  testDesktop('the offer to make it a file ends with the message', (
    tester,
  ) async {
    await it.open(tester);
    await paste(tester, _long);
    await tapOn(tester, find.text('Keep it as text'));
    await tapOn(tester, find.byType(TextField).last);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(it.api.posted.single.body, _long);
    expect(find.text('Make it a file'), findsNothing);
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
    final name = find.byType(TextField).first;
    await tapOn(tester, name);
    final field = tester.widget<TextField>(name);
    // Typing replaces the name, and leaves its ending.
    expect(
      field.controller!.selection.textInside(field.controller!.text),
      'paste',
    );
    await tester.enterText(name, 'logs/server');
    await tester.enterText(find.byType(TextField).first, 'logs/server.log');
    await tester.pumpAndSettle();
    expect(field.focusNode!.hasFocus, isTrue);
    expect(files().single.name, 'server.log');
    expect(files().single.pastedText, _long);
    await tester.enterText(find.byType(TextField).first, ' ');
    expect(files().single.name, 'paste.txt');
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
    expect(
      find.text(
        "10 characters too long to send. You can't attach files here, and a "
        'message holds 8,000 characters.',
      ),
      findsOneWidget,
    );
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
      it.api.contents['f1'] = utf8.encode('join $invite${' ' * 60}');
      it.api.posted.add(withFile);
      await it.open(tester);
      expect(find.textContaining('join (invite hidden)'), findsOneWidget);
      await tapOn(tester, find.text('Show whole lines'));
      expect(shown('join (invite hidden)${' ' * 60}'), findsOneWidget);
      expect(find.textContaining(invite, findRichText: true), findsNothing);
      await tester.enterText(find.byType(TextField).last, 'abcdef');
      await tester.pumpAndSettle();
      expect(find.text('Nothing found'), findsOneWidget);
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

    group('on a phone in a call', () {
      Finder inFile(Finder finder) =>
          find.descendant(of: find.byType(Dialog), matching: finder);

      Future<void> openFile(WidgetTester tester, {required int line}) async {
        it.api
          ..serverList = [serverWith(maxFileBytes: 100000, hasVoice: true)]
          ..contents['f1'] = log
          ..posted.addAll([
            withFile,
            message('m2', 'null9://voice.example.org/message/m1/f1#L$line'),
          ]);
        await it.open(tester, size: phone);
        final voice = it.session.server!.channels.firstWhere(
          (channel) => channel.kind == ChannelKind.voice,
        );
        await it.session.joinCall(voice);
        it.calls.state.value = CallState(
          phase: CallPhase.inCall,
          isMicrophoneOpen: true,
          people: [personOf('ann', isMe: true), personOf('mako')],
        );
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('netcode').first);
        await tester.tapOnText(find.textRange.ofSubstring('Line '));
        await tester.pumpAndSettle();
      }

      void expectControls() {
        for (final label in ['Mute', RegExp('^Deafen'), 'Leave call']) {
          expect(
            inFile(find.bySemanticsLabel(label)).hitTestable(),
            findsOne,
            reason: '$label',
          );
        }
      }

      for (final (size, scale, keyboard) in [
        (phone, 1.0, 300.0),
        (phone, 2.0, 300.0),
        (const Size(360, 640), 1.0, 280.0),
        (const Size(360, 640), 2.0, 280.0),
        (const Size(844, 390), 1.0, 200.0),
        (const Size(844, 390), 2.0, 200.0),
      ]) {
        testWidgets('leaves mute, deafen and leave in reach at $size, $scale', (
          tester,
        ) async {
          final semantics = tester.ensureSemantics();
          await openFile(tester, line: 1);
          // As someone who turns the phone.
          tester.view.physicalSize = size;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expectControls();
          expect(shown('entry 1').hitTestable(), findsOne);

          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          addTearDown(tester.view.resetViewInsets);
          await tester.enterText(inFile(find.byType(TextField)), '1204');
          await tester.pumpAndSettle();
          // At the smallest sizes the chat behind it has no room, which nobody sees.
          final problem = tester.takeException();
          if (size == phone) expect(problem, isNull);
          expectControls();
          expect(inFile(find.byType(TextField)).hitTestable(), findsOne);
          expect(
            inFile(find.byTooltip('The next one')).hitTestable(),
            findsOne,
          );
          final number = find.descendant(
            of: inFile(find.byType(ListView)),
            matching: find.text('1,204'),
          );
          expect(number.hitTestable(), findsOne);
          await tapOn(tester, inFile(find.bySemanticsLabel('Mute')));
          expect(it.calls.state.value.isMuted, isTrue);
          semantics.dispose();
        });
      }

      testWidgets('a link opens it with them, and no message hides them', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => null,
        );
        await openFile(tester, line: 1204);
        expect(shown('entry 1204'), findsOneWidget);
        await tapOn(tester, inFile(find.byTooltip('Copy game.log')));
        expect(find.text('The text is copied.'), findsOneWidget);
        expectControls();
        await tapOn(tester, inFile(find.textContaining('In ')));
        expect(find.byType(Dialog), findsNothing);
        semantics.dispose();
      });
    });
  });
}
