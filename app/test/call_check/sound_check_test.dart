import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/call_check/findings.dart';
import 'package:null9/call_check/sound_check.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_null9_api.dart';
import '../fake_voice.dart';
import 'fake_check_room.dart';

void main() {
  late FakeCallService calls;
  late VoiceInput voice;
  late FakeNull9Api api;
  late FakeCheckRoom room;
  late HeldPlayer player;
  late SoundCheck check;
  var isMutedByModerator = false;

  setUp(() {
    calls = FakeCallService();
    voice = voiceFor(calls);
    api = FakeNull9Api();
    room = FakeCheckRoom();
    player = HeldPlayer();
    isMutedByModerator = false;
    check = SoundCheck(
      voice: voice,
      api: api,
      makeRoom: () => room,
      player: player,
      isMutedByModerator: () => isMutedByModerator,
      network: () async => Network.wifi,
    );
  });

  /// Leaves no timer behind.
  void checkTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await calls.leave();
        voice.dispose();
        await tester.pump(const Duration(seconds: 10));
      });

  CallState call() => calls.state.value;

  Future<void> join({bool isMuted = false}) => calls.join(
    CallAccess.parse(
      server: 'wss://calls.example.org',
      token: 'token',
      testKey: 'a long enough key',
    ),
    isMuted: isMuted,
  );

  Future<void> settle(WidgetTester tester, [Duration? more]) async {
    await tester.pump(more);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  /// Up to the question.
  Future<void> sayIt(WidgetTester tester) async {
    unawaited(check.start());
    await settle(tester);
    expect(check.step, CheckStep.speaking);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    expect(check.step, CheckStep.playing);
    player.playing.last.finish();
    await settle(tester);
    expect(check.step, CheckStep.asking);
  }

  checkTest('goes from the sentence to a result', (tester) async {
    await sayIt(tester);
    expect(room.place, api.checkPlace);
    expect(room.isClosed, isTrue);
    check.answer(Heard.well);
    await settle(tester);
    expect(check.step, CheckStep.done);
    expect(check.findings.first.title, 'All is well on your side');
    expect(check.isOnlyHere, isFalse);
    expect(api.log.last, 'end the sound check');
  });

  checkTest('says that a voice is distorted', (tester) async {
    room.isDistorted = true;
    await sayIt(tester);
    check.answer(Heard.badly);
    await settle(tester);
    expect(check.findings.troubles, [Trouble.distorted]);
    expect(check.findings.first.title, 'Your voice is distorted');
  });

  checkTest('mutes in the call until the result', (tester) async {
    await join();
    expect(call().isMicrophoneOpen, isTrue);
    unawaited(check.start());
    // Before anything has been waited for.
    expect(call().isChecking, isTrue);
    expect(call().isMicrophoneOpen, isFalse);
    expect(api.log, isNot(contains('start a sound check')));
    await settle(tester);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    expect(calls.check.now!.isQuiet, isTrue);
    player.playing.single.finish();
    await settle(tester);
    expect(calls.check.now!.isQuiet, isFalse);
    expect(call().isMuted, isTrue);
    check.answer(Heard.well);
    await settle(tester);
    expect(call().isMuted, isFalse);
    expect(call().isChecking, isFalse);
    expect(check.findings.troubles, isEmpty);
  });

  checkTest('leaves someone muted who was muted before', (tester) async {
    await join(isMuted: true);
    await sayIt(tester);
    check.answer(Heard.well);
    await settle(tester);
    expect(call().isMuted, isTrue);
    expect(check.findings.troubles, [Trouble.muted]);
  });

  checkTest('says when a moderator muted them', (tester) async {
    await join(isMuted: true);
    isMutedByModerator = true;
    await sayIt(tester);
    check.answer(Heard.well);
    expect(check.findings.troubles, [Trouble.mutedByModerator]);
  });

  checkTest('whoever is muted meanwhile stays muted', (tester) async {
    await join();
    unawaited(check.start());
    await settle(tester);
    // As the session does for a moderator, and the person does with a hotkey.
    await calls.setMuted(true);
    expect(check.step, CheckStep.speaking);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    player.playing.single.finish();
    await settle(tester);
    check.answer(Heard.well);
    await settle(tester);
    expect(call().isMuted, isTrue);
    expect(call().isChecking, isFalse);
  });

  checkTest('a game that lets the voice open the microphone mutes them', (
    tester,
  ) async {
    await voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
    await join();
    unawaited(check.start());
    await settle(tester);
    voice.useForGame(const GameVoice(mode: VoiceMode.voiceActivation));
    await settle(tester);
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    await check.stop();
    await settle(tester);
    expect(call().isMuted, isTrue);
  });

  checkTest('unmuting ends the check and opens the microphone', (tester) async {
    await join(isMuted: true);
    unawaited(check.start());
    await settle(tester);
    await calls.setMuted(false);
    await settle(tester);
    expect(check.step, CheckStep.ready);
    expect(room.isClosed, isTrue);
    expect(api.log.last, 'end the sound check');
    expect(call().isMuted, isFalse);
  });

  checkTest('stopping leaves the microphone as it was', (tester) async {
    await join();
    room.holdOpen = Completer();
    unawaited(check.start());
    await settle(tester);
    expect(check.step, CheckStep.preparing);
    await check.stop();
    expect(call().isMuted, isFalse);
    room.holdOpen!.complete();
    await settle(tester, SoundCheck.sentence);
    expect(check.step, CheckStep.ready);
    expect(player.playing, isEmpty);
  });

  checkTest('stopping ends what plays', (tester) async {
    unawaited(check.start());
    await settle(tester);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    unawaited(check.stop());
    expect(player.playing.single.isStopped, isTrue);
    await settle(tester);
    expect(check.step, CheckStep.ready);
  });

  checkTest('someone else in the room ends it, and they stay muted', (
    tester,
  ) async {
    await join();
    unawaited(check.start());
    await settle(tester);
    room.failure.complete(CheckFailure.notPrivate);
    await settle(tester);
    expect(check.step, CheckStep.done);
    expect(check.findings.troubles, [Trouble.notPrivate]);
    expect(room.isClosed, isTrue);
    expect(call().isMuted, isTrue);
    expect(player.playing, isEmpty);
    expect(api.log.last, 'end the sound check');
  });

  checkTest('a lost connection ends it, and they stay muted', (tester) async {
    await join();
    unawaited(check.start());
    await settle(tester);
    room.failure.complete(CheckFailure.lost);
    await settle(tester);
    expect(check.findings.troubles, [Trouble.unreachable]);
    expect(call().isMuted, isTrue);
  });

  checkTest('without a server it checks the microphone alone', (tester) async {
    api.failure = ApiException.offline;
    unawaited(check.start());
    await settle(tester);
    expect(room.place, isNull);
    await settle(tester, SoundCheck.sentence);
    expect(check.step, CheckStep.done);
    expect(check.findings.troubles, [Trouble.unreachable]);
    expect(check.findings.loudest, 0.3);
    expect(player.playing, isEmpty);
  });

  checkTest('an old server leaves the sentence in this device', (tester) async {
    api.checkPlace = null;
    await sayIt(tester);
    expect(room.place, isNull);
    expect(check.isOnlyHere, isTrue);
    check.answer(Heard.well);
    // What could not be measured is no praise.
    expect(check.findings.first.title, 'Nothing wrong so far');
  });

  checkTest('without a microphone nothing is recorded', (tester) async {
    calls.check.problem = MicrophoneProblem.missing;
    unawaited(check.start());
    await settle(tester, const Duration(seconds: 2));
    expect(check.step, CheckStep.done);
    expect(room.isOpen, isFalse);
    expect(check.findings.troubles, [Trouble.noMicrophone]);
  });

  checkTest('silence is not played back', (tester) async {
    room.levels = List.filled(20, 0.001);
    unawaited(check.start());
    await settle(tester);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    expect(check.step, CheckStep.done);
    expect(check.findings.troubles, [Trouble.silent]);
    expect(player.playing, isEmpty);
  });

  checkTest('plays it again, and then forgets it', (tester) async {
    await sayIt(tester);
    unawaited(check.playAgain());
    await settle(tester);
    expect(check.step, CheckStep.playing);
    player.playing.last.finish();
    await settle(tester);
    check.answer(Heard.notAtAll);
    expect(check.findings.troubles, [Trouble.unheard]);
    await check.playAgain();
    expect(player.playing, hasLength(2));
  });

  checkTest('waits for someone who is deafened', (tester) async {
    await join();
    await calls.setDeafened(true);
    expect(check.mustUndeafen, isTrue);
    await check.start();
    expect(check.step, CheckStep.ready);
    expect(call().isChecking, isFalse);
  });

  checkTest('leaving the call, or joining one, ends it', (tester) async {
    await join();
    unawaited(check.start());
    await settle(tester);
    await calls.leave();
    await settle(tester);
    expect(check.step, CheckStep.ready);
    expect(check.notice, contains('your call changed'));

    room = FakeCheckRoom();
    unawaited(check.start());
    await settle(tester);
    expect(check.step, CheckStep.speaking);
    await join();
    await settle(tester);
    expect(check.step, CheckStep.ready);
    expect(room.isClosed, isTrue);
    expect(call().isMuted, isFalse);
  });

  checkTest('closing the window ends it', (tester) async {
    await join();
    unawaited(check.start());
    await settle(tester);
    check.dispose();
    await settle(tester);
    expect(room.isClosed, isTrue);
    expect(call().isMuted, isFalse);
  });
}
