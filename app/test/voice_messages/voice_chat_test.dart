import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/voice_messages/voice_draft.dart';
import 'package:voice_messages/voice_messages.dart';

import '../permissions/open_app.dart';

const _name = 'voice-message-0m42s.ogg';
const _record = 'Record a voice message';
const _warning =
    'Whoever runs this server can listen to voice messages in channels. '
    'Calls stay private.';

/// The whole app on a server that takes files, in the channel "netcode".
Future<OpenApp> _open(
  WidgetTester tester, {
  bool triesNext = true,
  Size size = desktop,
  Set<String> held = all,
  List<int>? voice,
}) async {
  final it = OpenApp();
  it.api.serverList = [serverWith(maxFileBytes: 25000000, held: held)];
  it.settings
    ..isTestVersion = true
    ..triesNext = triesNext;
  if (voice != null) {
    it.api.contents['v'] = voice;
    it.api.post(
      'netcode',
      '',
      by: 'tess',
      files: [SharedFile(id: 'v', name: _name, size: voice.length)],
    );
  }
  await it.open(tester, size: size);
  if (size == phone) await tapOn(tester, find.text('netcode'));
  return it;
}

/// The usual font of tests is much wider than any real one.
Future<void> _useRealFont(WidgetTester tester) => tester.runAsync(() async {
  final bytes = File('fonts/AtkinsonHyperlegibleNext.ttf').readAsBytesSync();
  final font = FontLoader('Atkinson Hyperlegible Next')
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await font.load();
});

Uint8List _voice(int seconds) =>
    (VoiceRecording()..add(Uint8List(voiceRate * 2 * seconds))).finish()!;

/// Lets what works beside the app get done.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await tester.pump();
  await tester.pump();
}

/// Records for [length] and stops.
Future<void> _recordFor(
  WidgetTester tester,
  OpenApp it,
  Duration length,
) async {
  await tapOn(tester, find.byTooltip(_record));
  it.recorder.hear(length);
  await tester.pump();
  await tester.tap(button('Stop'));
  await _settle(tester);
}

void main() {
  group('recording', () {
    testDesktop('is not there while the switch is off', (tester) async {
      await _open(tester, triesNext: false);
      expect(find.byTooltip('Add files'), findsOneWidget);
      expect(find.byTooltip(_record), findsNothing);
    });

    testDesktop('needs the permission for files', (tester) async {
      await _open(tester, held: {...all}..remove('attach_files'));
      expect(find.byTooltip('Send'), findsOneWidget);
      expect(find.byTooltip(_record), findsNothing);
    });

    testDesktop('starts with one press, and says who can listen', (
      tester,
    ) async {
      final it = await _open(tester);
      await tester.enterText(find.byType(TextField), 'Wait');
      await tapOn(tester, find.byTooltip(_record));
      expect(it.recorder.isRecording, isTrue);
      expect(find.text(_warning), findsOneWidget);
      it.recorder.hear(const Duration(seconds: 14));
      await tester.pump();
      expect(find.text('Recording 0:14'), findsOneWidget);
      await tester.tap(button('Stop'));
      await _settle(tester);
      expect(it.recorder.isRecording, isFalse);
      expect(it.api.posted, isEmpty, reason: 'nothing is sent by itself');
      expect(find.text(_warning), findsOneWidget);
      expect(find.text('0:14'), findsOneWidget);

      // It can be heard first.
      await tester.tap(find.byTooltip('Listen'));
      await _settle(tester);
      expect(it.voiceOutput.last.from, 0);
      await tester.tap(button('Send'));
      await _settle(tester);
      expect(it.voiceOutput.last.isOver, isTrue);
      expect(it.api.posted.single.files.single.name, 'voice-message-0m14s.ogg');
      expect(it.api.posted.single.body, '');
      expect(find.text('Wait'), findsOneWidget, reason: 'the text waits');
    });

    testDesktop('can be sent at once', (tester) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(seconds: 3));
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _settle(tester);
      expect(it.recorder.isRecording, isFalse);
      expect(it.api.posted.single.files.single.name, 'voice-message-0m03s.ogg');
      expect(find.text(_warning), findsNothing);
    });

    testDesktop('asks before it throws away more than a few words', (
      tester,
    ) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(seconds: 4));
      await tapOn(tester, find.byTooltip('Throw away'));
      await _settle(tester);
      expect(it.recorder.isRecording, isFalse);
      expect(find.text(_warning), findsNothing);

      await _recordFor(tester, it, const Duration(seconds: 5));
      await tapOn(tester, find.byTooltip('Throw away'));
      await tapOn(tester, button('Keep it'));
      expect(find.text(_warning), findsOneWidget);
      await tapOn(tester, find.byTooltip('Throw away'));
      await tapOn(tester, button('Throw away'));
      expect(find.text(_warning), findsNothing);
      expect(it.api.posted, isEmpty);
    });

    testDesktop('says how much is left, and is kept at the end', (
      tester,
    ) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(minutes: 9, seconds: 40));
      await tester.pump();
      expect(find.text('Recording 9:40, 0:20 left'), findsOneWidget);
      it.recorder.hear(const Duration(minutes: 1));
      await _settle(tester);
      await _settle(tester);
      expect(
        find.textContaining('a voice message can last 10 minutes'),
        findsOneWidget,
      );
      expect(it.api.posted, isEmpty);
      expect(button('Send'), findsOneWidget);
    });

    testDesktop('waits in its channel when the person leaves', (tester) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(seconds: 7));
      Finder sign() => find.descendant(
        of: find.byType(ChannelList),
        matching: find.byIcon(Icons.mic_none),
      );
      expect(sign(), findsNothing);
      await tapOn(tester, find.text('roadmap'));
      await _settle(tester);
      expect(it.recorder.isRecording, isFalse);
      expect(sign(), findsOneWidget);
      expect(find.text(_warning), findsNothing);
      await tapOn(tester, find.text('netcode').first);
      expect(find.text('0:07'), findsOneWidget);
      await tester.tap(button('Send'));
      await _settle(tester);
      expect(it.api.posted.single.channelId, 'netcode');
    });

    testDesktop('is not possible in a call, and a call ends it', (
      tester,
    ) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(seconds: 7));
      it.calls.state.value = const CallState(phase: CallPhase.joining);
      await _settle(tester);
      expect(it.recorder.isRecording, isFalse);
      expect(
        find.textContaining('because a call needs the microphone'),
        findsOneWidget,
      );
      await tester.tap(button('Send'));
      await _settle(tester);
      expect(it.api.posted, hasLength(1));
      await tester.tap(
        find.byTooltip('You are in a call, so your microphone is taken'),
      );
      await tester.pump();
      expect(it.recorder.starts, 1);
    });

    testDesktop('works from the command line too', (tester) async {
      final it = await _open(tester);
      it.settings.interface = commandLineInterface.id;
      await tester.pumpAndSettle();
      await _recordFor(tester, it, const Duration(seconds: 7));
      expect(find.text(_warning), findsOneWidget);
      it.session.selectChannel('roadmap');
      await tester.pumpAndSettle();
      expect(find.text(_warning), findsNothing);
      it.session.selectChannel('netcode');
      await tester.pumpAndSettle();
      await tester.tap(button('Send'));
      await _settle(tester);
      expect(it.api.posted.single.channelId, 'netcode');
      expect(find.text(_warning), findsNothing);
    });

    testDesktop('says why it could not start', (tester) async {
      final it = await _open(tester);
      it.recorder.problem = const CallException('No microphone.');
      await tapOn(tester, find.byTooltip(_record));
      expect(find.text('No microphone.'), findsOneWidget);
      await tapOn(tester, button('Close'));
      expect(find.byTooltip(_record), findsOneWidget);
    });

    testDesktop('ends when the switch goes off', (tester) async {
      final it = await _open(tester);
      await tapOn(tester, find.byTooltip(_record));
      it.settings.triesNext = false;
      await tester.pumpAndSettle();
      expect(it.recorder.isRecording, isFalse);
      expect(find.byTooltip('Send'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text, and ends when hidden', (
      tester,
    ) async {
      await _useRealFont(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final it = await _open(tester, size: const Size(360, 700));
      await tapOn(tester, find.text('netcode'));
      await tapOn(tester, find.byTooltip(_record));
      it.recorder.hear(const Duration(minutes: 9, seconds: 40));
      await tester.pump();
      expect(find.text('0:20 left'), findsOneWidget);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      addTearDown(() {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
      });
      expect(it.recorder.isRecording, isFalse);
      await _settle(tester);
      expect(it.session.timeline!.voiceDraft.value!.phase, DraftPhase.ready);
    });
  });

  group('a voice message in a channel', () {
    testDesktop('is a file like any other while the switch is off', (
      tester,
    ) async {
      final it = await _open(tester, triesNext: false, voice: _voice(42));
      expect(find.text(_name), findsOneWidget);
      expect(find.byTooltip('Play'), findsNothing);
      expect(find.byTooltip('Save $_name'), findsOneWidget);
      it.settings.triesNext = true;
      await tester.pumpAndSettle();
      expect(find.text(_name), findsNothing);
      expect(find.byTooltip('Play'), findsOneWidget);
    });

    testDesktop('loads and plays only when asked', (tester) async {
      final it = await _open(tester, voice: _voice(42));
      expect(find.text('0:42'), findsOneWidget);
      expect(it.api.log, isNot(contains('read v')));
      expect(it.voiceOutput.started, isEmpty);
      expect(
        find.bySemanticsLabel('Voice message from Tess, 42 seconds'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester);
      expect(it.api.log, contains('read v'));
      expect(it.voiceOutput.last.from, 0);
      it.voiceOutput.last.heard = 7 * voiceRate;
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('0:07 of 0:42'), findsOneWidget);
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(it.voiceOutput.last.isOver, isTrue);
      expect(find.text('0:07 of 0:42'), findsOneWidget);
    });

    testDesktop('jumps by click and by key, and changes its speed', (
      tester,
    ) async {
      final it = await _open(tester, voice: _voice(42));
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester);
      await tester.tap(find.byType(Slider));
      await _settle(tester);
      expect(it.voiceOutput.last.from, closeTo(21 * voiceRate, voiceRate));
      final middle = it.voiceOutput.last.from;
      for (var tabs = 0; tabs < 80; tabs++) {
        if (primaryFocus?.debugLabel == 'Place in the message') break;
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await _settle(tester);
      expect(it.voiceOutput.last.from, middle + 5 * voiceRate);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _settle(tester);
      expect(it.voiceOutput.last.from, middle);
      await tester.tap(find.text('1x'));
      await _settle(tester);
      expect(it.voiceOutput.last.speed, 1.5);
      expect(find.text('1.5x'), findsOneWidget);
    });

    testDesktop('stops when another channel opens', (tester) async {
      final it = await _open(tester, voice: _voice(42));
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester);
      await tapOn(tester, find.text('roadmap'));
      expect(it.voiceOutput.last.isOver, isTrue);
    });

    testDesktop('that is something else can only be saved', (tester) async {
      final it = await _open(tester, voice: [1, 2, 3]);
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester);
      expect(it.voiceOutput.started, isEmpty);
      expect(
        find.textContaining('This voice message can\'t be played'),
        findsOneWidget,
      );
      expect(find.byTooltip('Save $_name'), findsOneWidget);
    });

    testDesktop('says when it could not be loaded', (tester) async {
      final it = await _open(tester, voice: _voice(2));
      it.api.contents.clear();
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester);
      expect(find.textContaining('It was not loaded.'), findsOneWidget);
      expect(find.byTooltip('Play'), findsOneWidget);
    });
  });
}
