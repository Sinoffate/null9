import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/voice_messages/voice_draft.dart';

import 'direct_app.dart';

const _record = 'Record a voice message';

/// Lets what works beside the app get done.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pump();
  await tester.pump();
}

Future<(OpenApp, FakeChat)> _open(
  WidgetTester tester, {
  bool isGroup = false,
  int? maxFileBytes = 25000000,
}) async {
  final it = await openDirect(
    tester,
    before: (it) =>
        it.api.serverList = [serverWith(maxFileBytes: maxFileBytes)],
    chats: (direct) => [
      FakeChat(
        others: [tess, if (isGroup) mako],
        direct: direct,
        isGroup: isGroup,
        name: isGroup ? 'Raid leads' : '',
        entries: [
          DirectMessage(
            1,
            DateTime(2026, 12, 30, 18, 40),
            id: 'm1',
            authorId: 'tess',
            body: 'Say something',
          ),
        ],
      ),
    ],
  );
  await tapOn(tester, inList(isGroup ? 'Raid leads' : 'Tess'));
  return (it, it.direct!.chats.single);
}

void main() {
  testDesktop('a voice message goes only into the conversation', (
    tester,
  ) async {
    final (it, chat) = await _open(tester);
    await tester.enterText(composer('Tess'), 'Wait');
    await tapOn(tester, find.byTooltip(_record));
    expect(it.recorder.isRecording, isTrue);
    expect(find.text('Only Tess and you can listen to this.'), findsOneWidget);
    expect(find.textContaining('Whoever runs this server'), findsNothing);
    it.recorder.hear(const Duration(seconds: 14));
    await tester.pump();
    await tester.tap(button('Stop'));
    await _settle(tester);
    expect(it.recorder.isRecording, isFalse);
    expect(chat.outgoing, isEmpty, reason: 'nothing is sent by itself');

    await tester.tap(button('Send'));
    await _settle(tester);
    final sent = chat.outgoing.single;
    expect(sent.files.single.name, 'voice-message-0m14s.ogg');
    expect(sent.body, '');
    expect(it.api.posted, isEmpty);
    expect(chat.voiceDraft.value, isNull);
    expect(find.text('Wait'), findsOneWidget, reason: 'the text waits');
  });

  testDesktop('it can answer a message', (tester) async {
    final (it, chat) = await _open(tester);
    await chooseFor(tester, 'Say something', 'Reply');
    await tapOn(tester, find.byTooltip(_record));
    it.recorder.hear(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Replying to Tess'), findsOneWidget);
    await tester.tap(find.byTooltip('Send'));
    await _settle(tester);
    expect(chat.outgoing.single.replyTo, 'm1');
    expect(find.text('Replying to Tess'), findsNothing);
  });

  testDesktop('in a group it says that the group can listen', (tester) async {
    await _open(tester, isGroup: true);
    await tapOn(tester, find.byTooltip(_record));
    expect(
      find.text('Only the people in this group can listen to this.'),
      findsOneWidget,
    );
  });

  testDesktop('leaving stops the recording and keeps it', (tester) async {
    final (it, chat) = await _open(tester);
    await tapOn(tester, find.byTooltip(_record));
    it.recorder.hear(const Duration(seconds: 6));
    await tester.pump();
    await tester.tap(find.text('netcode').first);
    await _settle(tester);
    await _settle(tester);
    expect(it.recorder.isRecording, isFalse);
    expect(chat.voiceDraft.value!.phase, DraftPhase.ready);
    expect(find.byTooltip('Listen'), findsNothing);

    await tester.tap(inList('Tess'));
    await _settle(tester);
    expect(find.byTooltip('Listen'), findsOneWidget);
  });

  testDesktop('a warning stops the recording, and nothing can be sent', (
    tester,
  ) async {
    final (it, chat) = await _open(tester);
    await tapOn(tester, find.byTooltip(_record));
    it.recorder.hear(const Duration(seconds: 6));
    await tester.pump();
    chat.change(() => chat.hold = const HoldRefused());
    await _settle(tester);
    expect(it.recorder.isRecording, isFalse);
    expect(find.byTooltip('Send'), findsNothing);
    expect(button('Send'), findsNothing);
    chat.change(() => chat.hold = null);
    await _settle(tester);
    expect(find.byTooltip('Listen'), findsOneWidget);
    expect(chat.outgoing, isEmpty);
  });

  testDesktop('there is no recording on a server without files', (
    tester,
  ) async {
    await _open(tester, maxFileBytes: null);
    expect(composer('Tess'), findsOneWidget);
    expect(find.byTooltip(_record), findsNothing);
  });
}
