import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/type_to_talk/type_to_talk.dart';
import 'package:speech/speech.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../soundboard/fake_sounds.dart';
import 'fake_speech.dart';

void main() {
  late FakeCallService calls;
  late FakeSpeech speech;
  late FakeSoundPlayer player;
  late Settings settings;
  late TypeToTalk talk;
  late bool isSoundNext;

  setUp(() {
    calls = FakeCallService()
      ..state.value = const CallState(phase: CallPhase.inCall);
    speech = FakeSpeech();
    player = FakeSoundPlayer();
    settings = Settings(FakeSettingsStore());
    isSoundNext = false;
    talk = TypeToTalk(
      calls: calls,
      settings: settings,
      maker: speech,
      player: player,
      speakerId: () => 's2',
      isSoundNext: () => isSoundNext,
    );
    addTearDown(() => talk.dispose());
  });

  void say(String text) => talk
    ..draft = text
    ..say();

  List<String> waiting() => [for (final line in talk.waiting) line.text];

  Future<void> look(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 150));

  Future<void> endSound(WidgetTester tester) async {
    calls.soundPosition = null;
    await look(tester);
  }

  testWidgets('goes to the others and to the person', (tester) async {
    say('  Go left  ');
    expect(talk.draft, isEmpty);
    await look(tester);
    expect(speech.spoken, ['Go left']);
    expect(calls.sentSound, SentSound.line);
    expect(calls.playedSound, hasLength(speechRate));
    expect(player.played.single.speakerId, 's2');
    expect(talk.reading?.text, 'Go left');
    await endSound(tester);
    expect(talk.reading, isNull);
    // The end of it is still on its way to the person's ears.
    expect(player.played.single.isOver, isFalse);
  });

  testWidgets('works for someone who muted themselves', (tester) async {
    calls.state.value = const CallState(phase: CallPhase.inCall, isMuted: true);
    say('Go left');
    await look(tester);
    expect(calls.sentSound, SentSound.line);
    expect(calls.state.value.isMuted, isTrue);
    talk.stop();
    await look(tester);
  });

  testWidgets('lines wait for each other, and skipping goes on', (
    tester,
  ) async {
    say('One');
    say('Two');
    say('Three');
    await look(tester);
    expect(speech.spoken, ['One']);
    expect(waiting(), ['Two', 'Three']);
    await endSound(tester);
    expect(talk.reading?.text, 'Two');
    talk.skip();
    expect(calls.sentSound, isNull);
    await look(tester);
    expect(player.played[1].isOver, isTrue);
    expect(talk.reading?.text, 'Three');
    talk.stop();
    await look(tester);
    expect(talk.reading, isNull);
  });

  testWidgets('five lines wait at most, and each can be taken back', (
    tester,
  ) async {
    for (var i = 0; i <= TypeToTalk.mostWaiting; i++) {
      expect(talk.isFull, isFalse);
      say('$i');
    }
    expect(talk.isFull, isTrue);
    say('6');
    // Nothing that was typed is lost.
    expect(talk.draft, '6');
    talk.remove(talk.waiting[1]);
    expect(waiting(), ['1', '3', '4', '5']);
    expect(talk.canSay, isTrue);
    talk.stop();
    await look(tester);
  });

  testWidgets('a line waits for a sound, and leaves it alone', (tester) async {
    isSoundNext = true;
    await calls.playSound(Int16List(9));
    say('One');
    await look(tester);
    expect(calls.sentSound, SentSound.board);
    expect(talk.isHeld, isTrue);
    talk.stop();
    await look(tester);
    expect(calls.sentSound, SentSound.board);
    say('Two');
    await look(tester);
    isSoundNext = false;
    await endSound(tester);
    expect(calls.sentSound, SentSound.line);
    expect(talk.isHeld, isFalse);
    talk.stop();
    await look(tester);
  });

  for (final (what, state) in [
    (
      'a moderator mutes the person',
      const CallState(phase: CallPhase.inCall, maySpeak: false),
    ),
    ('the call ends', const CallState()),
    ('they go to another channel', const CallState(phase: CallPhase.joining)),
  ]) {
    testWidgets('everything stops when $what', (tester) async {
      say('One');
      say('Two');
      talk.draft = 'Three';
      await look(tester);
      calls.state.value = state;
      expect(calls.sentSound, isNull);
      expect(talk.waiting, isEmpty);
      await look(tester);
      expect(talk.reading, isNull);
      expect(player.played.single.isOver, isTrue);
      final isStillInCall = state.phase == CallPhase.inCall;
      expect(talk.wasStopped, isStillInCall);
      expect(talk.draft, isStillInCall ? 'Three' : isEmpty);
      say('Four');
      await look(tester);
      expect(speech.spoken, ['One']);
      await tester.pump(const Duration(seconds: 10));
      expect(talk.wasStopped, isFalse);
    });
  }

  testWidgets('nothing is sent if it stops while the voice is made', (
    tester,
  ) async {
    speech.hold = Completer();
    say('One');
    await look(tester);
    calls.state.value = const CallState();
    speech.hold!.complete();
    await look(tester);
    expect(calls.playedSound, isNull);
    expect(talk.problem, isNull);
  });

  testWidgets('someone who is deafened hears nothing', (tester) async {
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      isDeafened: true,
    );
    say('One');
    await look(tester);
    expect(calls.sentSound, SentSound.line);
    expect(player.played, isEmpty);
    await endSound(tester);
  });

  testWidgets('a line has at most 300 characters, and is never cut', (
    tester,
  ) async {
    say('é' * 301);
    expect(talk.length, 301);
    expect(talk.draft, hasLength(301));
    expect(talk.reading, isNull);
    say('   ');
    expect(talk.reading, isNull);
    say('é' * 300);
    await look(tester);
    expect(speech.spoken.single, 'é' * 300);
    await endSound(tester);
  });

  testWidgets('a line that failed comes back, and the next goes on', (
    tester,
  ) async {
    speech.error = StateError('One');
    say('One');
    await look(tester);
    expect((talk.draft, talk.problem), ('One', TalkProblem.failed));
    expect(calls.playedSound, isNull);
    // Typing makes it an ordinary draft again.
    talk.draft = 'One!';
    expect(talk.problem, isNull);
    speech.error = null;
    talk.say();
    await look(tester);
    expect(talk.reading?.text, 'One!');
    await endSound(tester);
  });

  testWidgets('a line that failed waits while another one is typed', (
    tester,
  ) async {
    speech.length = 0;
    say('🎉');
    talk.draft = 'Next';
    await look(tester);
    expect(talk.draft, 'Next');
    final (line, problem) = talk.unread.single;
    expect((line.text, problem), ('🎉', TalkProblem.unreadable));
    speech.length = 9;
    talk.tryAgain(line);
    await look(tester);
    expect(talk.unread, isEmpty);
    expect(talk.reading?.text, '🎉');
    await endSound(tester);
  });

  testWidgets('a line comes back when the call does not take it', (
    tester,
  ) async {
    calls.soundError = const CallException('No.');
    say('One');
    await look(tester);
    expect((talk.draft, talk.problem), ('One', TalkProblem.failed));
  });

  testWidgets('goes on after the own speaker failed', (tester) async {
    player.failure = StateError('One');
    say('One');
    await look(tester);
    expect((talk.draft, talk.problem), ('One', TalkProblem.failed));
    expect(calls.sentSound, isNull);
    player.failure = null;
    say('Two');
    await look(tester);
    expect(talk.reading?.text, 'Two');
    await endSound(tester);
  });

  testWidgets('finds out that there is no voice', (tester) async {
    speech.error = SpeechProblem.noVoice;
    say('One');
    say('Two');
    await look(tester);
    expect(talk.voices, isEmpty);
    expect(speech.spoken, ['One']);
    expect(talk.draft, 'One');
    await talk.findVoices();
    expect(talk.voices, hasLength(2));
  });

  testWidgets('uses the chosen voice, and keeps the choice', (tester) async {
    talk.voiceId = 'v2';
    say('One');
    await look(tester);
    expect(speech.voiceId, 'v2');
    expect(settings.choice<String>('type_to_talk.voice'), 'v2');
    await endSound(tester);
  });
}
