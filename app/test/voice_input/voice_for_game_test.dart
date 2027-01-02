import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import 'fake_watcher.dart';

void main() {
  late FakeCallService calls;
  late FakeWatcher watcher;
  late VoiceInput input;
  late List<VoiceSettings> saved;

  const byKey = VoiceSettings(mode: VoiceMode.pushToTalk, talkKey: HoldKey.f9);
  const byVoice = VoiceSettings(talkKey: HoldKey.f9);
  const gameByKey = GameVoice(mode: VoiceMode.pushToTalk, talkKey: HoldKey.v);
  const gameByVoice = GameVoice(mode: VoiceMode.voiceActivation);
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );

  void run(
    VoiceSettings settings,
    void Function(FakeAsync time) body, {
    bool joins = true,
  }) => fakeAsync((time) {
    calls = FakeCallService();
    watcher = FakeWatcher();
    saved = [];
    input = voiceFor(
      calls,
      watcher: watcher,
      settings: settings,
      save: saved.add,
    );
    if (joins) input.join(access);
    time.flushMicrotasks();
    body(time);
    input.dispose();
    time.flushMicrotasks();
  });

  void use(FakeAsync time, GameVoice? game) {
    input.useForGame(game);
    time.flushMicrotasks();
  }

  void talk() => calls.level.add(0.5);

  test('a game brings its own talk key, and the normal one comes back', () {
    run(byKey, (time) {
      use(time, gameByKey);
      expect(input.settings.talkKey, HoldKey.v);
      expect((watcher.watching, watcher.afterRelease), (HoldKey.v, true));
      expect(calls.state.value.isMuted, isFalse);
      use(time, null);
      expect(input.settings, same(byKey));
      expect((watcher.watching, watcher.afterRelease), (HoldKey.f9, true));
      expect(saved, isEmpty);
    });
  });

  test('what is the same in the game leaves the talk key alone', () {
    run(byKey, (time) {
      final starts = watcher.starts;
      use(time, const GameVoice(joinSounds: 0.1));
      expect(input.settings.joinSounds, 0.1);
      expect(watcher.starts, starts);
    });
  });

  for (final (name, settings, game) in [
    ('starting', byKey, gameByVoice),
    ('ending', byVoice, gameByKey),
  ]) {
    test('$name a game mutes whoever would be heard by voice then', () {
      run(settings, (time) {
        if (settings == byVoice) {
          use(time, game);
          expect(input.notice, isNull);
          calls.setMuted(false);
        }
        use(time, settings == byVoice ? null : game);
        expect(input.settings.mode, VoiceMode.voiceActivation);
        talk();
        expect(calls.state.value.isMuted, isTrue);
        expect(input.notice, contains('muted'));
      });
    });
  }

  test('says why the person is muted, until they unmute themselves', () {
    run(byKey, (time) {
      expect(input.mutedBecause, isNull);
      input.useForGame(gameByVoice, why: 'Valheim started');
      time.flushMicrotasks();
      expect(input.mutedBecause, 'Valheim started');
      expect(input.notice, contains('because Valheim started'));

      // The next call starts the same way.
      calls.leave();
      time.flushMicrotasks();
      input.join(access);
      time.flushMicrotasks();
      expect(input.mutedBecause, 'Valheim started');

      calls.setMuted(false);
      time.flushMicrotasks();
      expect((input.mutedBecause, input.notice), (null, null));
      calls.setMuted(true);
      time.flushMicrotasks();
      expect(input.mutedBecause, isNull);
    });
  });

  test('gives no reason to someone who muted themselves', () {
    run(byKey, (time) {
      calls.setMuted(true);
      input.useForGame(gameByVoice, why: 'Valheim started');
      time.flushMicrotasks();
      expect(input.mutedBecause, isNull);
    });
  });

  test('someone who is muted stays so, and hears nothing about it', () {
    run(byKey, (time) {
      calls.setMuted(true);
      use(time, gameByVoice);
      expect(calls.state.value.isMuted, isTrue);
      expect(input.notice, isNull);
      use(time, null);
      expect(calls.state.value.isMuted, isTrue);
    });
  });

  test('after a switch outside a call, the next one starts muted', () {
    run(byKey, joins: false, (time) {
      use(time, gameByVoice);
      expect(input.settings.mode, VoiceMode.voiceActivation);
      expect(input.notice, isNull);
      expect(watcher.starts, 0);
      void joinAgain() {
        input.join(access);
        time.flushMicrotasks();
      }

      joinAgain();
      talk();
      expect(calls.state.value.isMuted, isTrue);
      expect(input.notice, contains('muted'));
      // Until the person unmutes themselves.
      calls.leave();
      time.flushMicrotasks();
      joinAgain();
      expect(calls.state.value.isMuted, isTrue);
      calls.setMuted(false);
      calls.leave();
      time.flushMicrotasks();
      joinAgain();
      expect(calls.state.value.isMuted, isFalse);
    });
  });

  test('a game that came and went outside a call mutes nobody', () {
    run(byKey, joins: false, (time) {
      use(time, gameByVoice);
      use(time, null);
      input.join(access);
      time.flushMicrotasks();
      expect((calls.state.value.isMuted, input.notice), (false, null));
    });
  });

  test('choosing to talk by voice needs no muting in the next call', () {
    run(byKey, joins: false, (time) {
      use(time, gameByVoice);
      input
        ..change(input.settings.withMode(VoiceMode.pushToTalk))
        ..change(input.settings.withMode(VoiceMode.voiceActivation))
        ..join(access);
      time.flushMicrotasks();
      expect(calls.state.value.isMuted, isFalse);
    });
  });

  test('viewers stop hearing someone who would be heard by voice then', () {
    run(byKey, joins: false, (time) {
      calls.viewerVoice.turnOn();
      time.flushMicrotasks();
      use(time, gameByVoice);
      expect(calls.viewerVoice.state.value.isOn, isFalse);
      expect(calls.viewerVoice.state.value.notice, isNotNull);
      expect(input.settings.mode, VoiceMode.voiceActivation);
    });
  });

  test('waits while the talk key is held, and for the end of the word', () {
    run(byKey, (time) {
      watcher.hold(true);
      use(time, gameByKey);
      time.elapse(const Duration(minutes: 1));
      expect(input.settings.talkKey, HoldKey.f9);
      expect(calls.isMicrophoneOpen, isTrue);
      watcher.hold(false);
      time.flushMicrotasks();
      expect(calls.isMicrophoneOpen, isTrue);
      expect(input.settings.talkKey, HoldKey.f9);
      time.elapse(const Duration(seconds: 1));
      expect(calls.isMicrophoneOpen, isFalse);
      expect(input.settings.talkKey, HoldKey.v);
    });
  });

  test('a game that ended while the key was held changes nothing', () {
    run(byKey, (time) {
      watcher.hold(true);
      use(time, gameByVoice);
      use(time, null);
      watcher.hold(false);
      time.elapse(const Duration(seconds: 1));
      expect(input.settings, same(byKey));
      expect(calls.state.value.isMuted, isFalse);
    });
  });

  test('waits while someone is deafened, who then stays muted', () {
    run(byKey, (time) {
      calls.setDeafened(true);
      use(time, gameByVoice);
      expect(input.settings.mode, VoiceMode.pushToTalk);
      calls.setDeafened(false);
      time.flushMicrotasks();
      talk();
      expect(input.settings.mode, VoiceMode.voiceActivation);
      expect(calls.state.value.isMuted, isTrue);
    });
  });

  test('waits while a whisper key is held', () {
    run(byKey, (time) {
      calls.showWhispers(const CallWhispers(heldKey: 'friends'));
      use(time, gameByKey);
      expect(input.settings.talkKey, HoldKey.f9);
      calls.showWhispers(const CallWhispers());
      time.flushMicrotasks();
      expect(input.settings.talkKey, HoldKey.v);
    });
  });

  test('does not switch if muting fails', () {
    run(byKey, (time) {
      calls.muteFails = true;
      use(time, gameByVoice);
      expect(input.settings.mode, VoiceMode.pushToTalk);
      expect(calls.state.value.isMuted, isFalse);
    });
  });

  test(
    'a change by the person counts at once and stays, but keeps the rest',
    () {
      run(byKey, (time) {
        use(time, const GameVoice(talkKey: HoldKey.v, joinSounds: 0.1));
        input.change(input.settings.withTalkKey(HoldKey.b));
        time.flushMicrotasks();
        expect(input.settings.talkKey, HoldKey.b);
        expect(input.settings.joinSounds, 0.1);
        expect((saved.last.talkKey, saved.last.joinSounds), (HoldKey.b, 0.5));
        use(time, null);
        expect(input.settings.talkKey, HoldKey.b);
        expect(input.settings.joinSounds, 0.5);
      });
    },
  );

  test('another change does not keep what belongs to the game', () {
    run(byKey, (time) {
      use(time, gameByKey);
      input.change(input.settings.withSounds(false));
      expect(saved.last.sounds, isFalse);
      expect(saved.last.talkKey, HoldKey.f9);
      expect(input.settings.talkKey, HoldKey.v);
    });
  });

  test('says what the game could not have, once it is used', () {
    run(byKey, (time) {
      watcher.hold(true);
      input.useForGame(gameByKey, notice: 'V is taken.');
      time.flushMicrotasks();
      expect(input.notice, isNull);
      watcher.hold(false);
      time.elapse(const Duration(seconds: 1));
      expect(input.notice, 'V is taken.');
    });
  });

  test('that does not hide that the person is muted', () {
    run(byKey, (time) {
      input.useForGame(gameByVoice, notice: 'V is taken.');
      time.flushMicrotasks();
      expect(input.notice, allOf(contains('muted'), contains('V is taken.')));
    });
  });

  test('a hotkey can take the talk key that the game hides', () {
    run(byKey, (time) {
      use(time, gameByKey);
      input.giveUpKey(HoldKey.b);
      expect(saved, isEmpty);
      input.giveUpKey(HoldKey.f9);
      expect(saved.last.talkKey, isNull);
      expect(input.settings.talkKey, HoldKey.v);
      expect(input.notice, contains('no key'));
      use(time, null);
      expect(input.settings.talkKey, isNull);
    });
  });

  test('a hotkey can take a talk key that still waits for the game', () {
    run(byKey, (time) {
      watcher.hold(true);
      use(time, gameByKey);
      input.giveUpKey(HoldKey.v);
      watcher.hold(false);
      time.elapse(const Duration(seconds: 1));
      expect(input.settings.talkKey, HoldKey.f9);
      expect(saved, isEmpty);
    });
  });

  test(
    'a hotkey that takes the talk key of the game leaves the normal one',
    () {
      run(byKey, (time) {
        use(time, gameByKey);
        input.giveUpKey(HoldKey.v);
        time.flushMicrotasks();
        expect(input.settings.talkKey, HoldKey.f9);
        expect((watcher.watching, watcher.afterRelease), (HoldKey.f9, true));
        expect(input.settings.mode, VoiceMode.pushToTalk);
        expect(saved, isEmpty);
      });
    },
  );
}
