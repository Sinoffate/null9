import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import 'fake_microphone.dart';
import 'fake_recorder.dart';
import 'fake_watcher.dart';

void main() {
  late FakeCallService calls;
  late FakeWatcher watcher;
  late FakeTest microphoneTest;
  late FakeRecorder recorder;
  late VoiceInput input;
  late List<VoiceSettings> saved;

  const talkKey = VoiceSettings(
    mode: VoiceMode.pushToTalk,
    talkKey: HoldKey.f9,
  );
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );

  void run(VoiceSettings settings, void Function(FakeAsync) body) {
    fakeAsync((async) {
      calls = FakeCallService();
      watcher = FakeWatcher();
      microphoneTest = FakeTest();
      recorder = FakeRecorder();
      saved = [];
      input = VoiceInput(
        calls: calls,
        watcher: watcher,
        test: microphoneTest,
        recorder: recorder,
        save: (settings) async => saved.add(settings),
        settings: settings,
      );
      body(async);
      input.dispose();
      async.flushMicrotasks();
    });
  }

  void join(FakeAsync async) {
    input.join(access);
    async.flushMicrotasks();
  }

  test('nobody is heard before they hold their key', () {
    run(talkKey, (async) {
      join(async);
      expect(calls.isMicrophoneOpen, isFalse);
      watcher.hold(true);
      expect(calls.isMicrophoneOpen, isTrue);
      watcher.hold(false);
      async.elapse(const Duration(seconds: 1));
      expect(calls.isMicrophoneOpen, isFalse);
    });
  });

  test('even voices and microphone alerts reach the calls at once', () {
    run(const VoiceSettings(), (async) {
      expect((calls.evensVoices, calls.hasMicrophoneAlerts), (false, true));
      input.change(input.settings.withEvenVoices(true));
      expect((calls.evensVoices, calls.hasMicrophoneAlerts), (true, true));
      input.change(input.settings.withMicrophoneAlerts(false));
      expect((calls.evensVoices, calls.hasMicrophoneAlerts), (true, false));
      expect(saved.last.evenVoices, isTrue);
    });
    run(const VoiceSettings(evenVoices: true, microphoneAlerts: false), (_) {
      expect((calls.evensVoices, calls.hasMicrophoneAlerts), (true, false));
    });
  });

  test('joining ends a microphone test first', () {
    run(talkKey, (async) {
      microphoneTest.start();
      join(async);
      expect(microphoneTest.isRunning, isFalse);
    });
  });

  test('joining ends a recording first, and none begins in a call', () {
    run(const VoiceSettings(noise: NoiseSuppression.builtIn), (async) {
      var ends = 0;
      Future<void> record() => input.record(
        onSound: (_) {},
        onEnded: () => ends++,
        isCancelled: () => false,
      );
      microphoneTest.start();
      unawaited(record());
      async.flushMicrotasks();
      expect(microphoneTest.isRunning, isFalse);
      expect(recorder.isRecording, isTrue);
      expect(recorder.noise, NoiseSuppression.builtIn);
      join(async);
      expect(recorder.isRecording, isFalse);
      expect(ends, 1);
      expect(input.canRecord, isFalse);
      expect(record(), throwsA(isA<CallException>()));
      async.flushMicrotasks();
      expect(recorder.starts, 1);
    });
  });

  test('talking to viewers ends a recording too', () {
    run(talkKey, (async) {
      unawaited(
        input.record(onSound: (_) {}, onEnded: () {}, isCancelled: () => false),
      );
      async.flushMicrotasks();
      calls.viewerVoice.turnOn();
      expect(recorder.isRecording, isFalse);
      expect(input.canRecord, isFalse);
    });
  });

  test('the choice for background noise reaches the calls', () {
    run(const VoiceSettings(noise: NoiseSuppression.off), (async) {
      expect(calls.noiseSuppression, NoiseSuppression.off);
      input.change(input.settings.withNoise(NoiseSuppression.builtIn));
      async.flushMicrotasks();
      expect(calls.noiseSuppression, NoiseSuppression.builtIn);
      expect(saved.single.noise, NoiseSuppression.builtIn);
    });
  });

  test('voice activation opens on the level of the call', () {
    run(const VoiceSettings(threshold: 0.2), (async) {
      join(async);
      expect(calls.isMicrophoneOpen, isFalse);
      calls.level.add(0.5);
      expect(calls.isMicrophoneOpen, isTrue);
    });
  });

  test('watches the key only during a call', () {
    run(talkKey, (async) {
      async.flushMicrotasks();
      expect(watcher.watching, isNull);
      join(async);
      expect(watcher.watching, HoldKey.f9);
      calls.leave();
      async.flushMicrotasks();
      expect(watcher.watching, isNull);
    });
  });

  test('a new key is tried in the settings, then let go', () {
    run(const VoiceSettings(), (async) {
      watcher.result = const Refused();
      input.change(talkKey);
      async.flushMicrotasks();
      expect(watcher.starts, 1);
      expect(watcher.watching, isNull);
      expect(input.keyResult, isA<Refused>());
      expect(saved.single.talkKey, HoldKey.f9);
    });
  });

  test('watches again after the system stopped it', () {
    run(talkKey, (async) {
      join(async);
      watcher.lose();
      async.flushMicrotasks();
      expect(watcher.watching, HoldKey.f9);
    });
  });

  group('for viewers, without a call', () {
    test('the microphone waits for the key too', () {
      run(talkKey, (async) {
        microphoneTest.start();
        calls.isMicrophoneOpen = false;
        calls.viewerVoice.turnOn();
        async.flushMicrotasks();
        expect(microphoneTest.isRunning, isFalse);
        expect(calls.isMicrophoneOpen, isFalse);
        watcher.hold(true);
        expect(calls.isMicrophoneOpen, isTrue);
        calls.viewerVoice.turnOff();
        async.flushMicrotasks();
        expect(calls.isMicrophoneOpen, isFalse);
        expect(watcher.watching, isNull);
      });
    });

    test('it goes on after a call, and begins closed again', () {
      run(const VoiceSettings(threshold: 0.2), (async) {
        calls.viewerVoice.turnOn();
        join(async);
        calls.level.add(0.5);
        expect(calls.isMicrophoneOpen, isTrue);
        calls.leave();
        async.flushMicrotasks();
        expect(calls.isMicrophoneOpen, isFalse);
        calls.level.add(0.5);
        expect(calls.isMicrophoneOpen, isTrue);
      });
    });

    test('nobody hears another microphone that they did not choose', () {
      run(const VoiceSettings(microphoneId: 'm2'), (async) {
        calls.viewerVoice.turnOn();
        async.flushMicrotasks();
        expect(calls.microphone?.id, 'm2');
        calls.microphoneList = [calls.microphoneList.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.viewerVoice.state.value.isOn, isFalse);
        expect(calls.viewerVoice.state.value.notice, contains('unplugged'));
        expect(calls.state.value.isMuted, isFalse);
      });
    });
  });

  group('devices', () {
    const headset = VoiceSettings(microphoneId: 'm2');

    test('a call uses the chosen microphone without a notice', () {
      run(headset, (async) {
        join(async);
        expect(calls.microphone?.id, 'm2');
        expect(input.notice, isNull);
      });
    });

    test("Null9's own sounds go where the voices go, unless chosen", () {
      run(const VoiceSettings(speakerId: 's1'), (async) {
        expect(input.speakerForSounds, 's1');
        input.change(input.settings.withSoundsSpeaker('s2'));
        async.flushMicrotasks();
        expect(input.speakerForSounds, 's2');
      });
    });

    test("without their own speaker, Null9's sounds go to the voices", () {
      run(const VoiceSettings(speakerId: 's1', soundsSpeakerId: 's2'), (async) {
        join(async);
        expect(input.speakerForSounds, 's2');
        final all = calls.speakerList;
        calls.speakerList = [all.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(input.speakerForSounds, 's1');
        expect(input.settings.soundsSpeakerId, 's2');
        calls.speakerList = all;
        async.elapse(VoiceInput.deviceCheck);
        expect(input.speakerForSounds, 's2');
      });
    });

    test("the system's choice is left alone", () {
      run(const VoiceSettings(), (async) {
        join(async);
        async.elapse(VoiceInput.deviceCheck * 3);
        expect(calls.microphone, isNull);
        expect(input.notice, isNull);
      });
    });

    test('unplugging switches, says so, and leaves a mute alone', () {
      run(headset, (async) {
        join(async);
        calls.setMuted(true);
        final all = calls.microphoneList;
        calls.microphoneList = [all.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.microphone?.id, 'm1');
        expect(
          input.notice,
          'Headset microphone was unplugged. Using Desk microphone.',
        );
        expect(calls.state.value.isMuted, isTrue);
        expect(calls.isMicrophoneOpen, isFalse);
        expect(input.settings.microphoneId, 'm2', reason: 'the choice stays');

        calls.microphoneList = all;
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.microphone?.id, 'm2');
        expect(input.notice, 'Headset microphone is connected again.');
        expect(calls.state.value.isMuted, isTrue);
      });
    });

    test('unplugging mutes before another microphone is used', () {
      run(headset, (async) {
        join(async);
        calls.level.add(0.9);
        expect(calls.isMicrophoneOpen, isTrue);
        calls.microphoneList = [calls.microphoneList.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
        expect(
          input.notice,
          'Headset microphone was unplugged, so you are muted. '
          'Unmute to use Desk microphone.',
        );
      });
    });

    test("unplugging the system's choice mutes too", () {
      run(const VoiceSettings(), (async) {
        join(async);
        calls.microphoneList = [calls.microphoneList.last];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
        expect(calls.microphone?.id, 'm2');
      });
    });

    test('a new default on Linux mutes nobody', () {
      run(const VoiceSettings(), (async) {
        AudioDevice named(String name) => AudioDevice(id: name, name: name);
        calls.microphoneList = [
          for (final name in ['default: A', 'A', 'B']) named(name),
        ];
        join(async);
        calls.microphoneList = [
          for (final name in ['default: B', 'A', 'B']) named(name),
        ];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isFalse);
        calls.microphoneList = [
          for (final name in ['default: B', 'B']) named(name),
        ];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
        expect(input.notice, startsWith('A was unplugged'));
        expect(input.notice, endsWith('Unmute to use B.'));
      });
    });

    test('unplugging one of two with the same name mutes', () {
      run(const VoiceSettings(microphoneId: 'x'), (async) {
        calls.microphoneList = const [
          AudioDevice(id: 'y', name: 'USB microphone'),
          AudioDevice(id: 'x', name: 'USB microphone'),
        ];
        join(async);
        calls.microphoneList = [calls.microphoneList.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
      });
    });

    test('a first microphone does not open by itself', () {
      run(const VoiceSettings(), (async) {
        final all = calls.microphoneList;
        calls.microphoneList = const [];
        join(async);
        expect(input.notice, isNull);
        calls.microphoneList = all;
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
      });
    });

    test('unplugging a headset from a phone mutes, and it still chooses', () {
      const inside = AudioDevice(id: 'microphone-bottom', name: 'Built-in');
      const headset = AudioDevice(id: 'wired-headset', name: 'Headset');
      run(const VoiceSettings(), (async) {
        calls
          ..systemMovesMicrophone = true
          ..microphoneList = const [inside];
        join(async);
        for (var i = 0; i < 2; i++) {
          // The phone moves to it by itself.
          calls.microphoneList = const [headset, inside];
          async.elapse(VoiceInput.deviceCheck);
          expect(calls.state.value.isMuted, isFalse);
          calls.microphoneList = const [inside];
          async.elapse(VoiceInput.deviceCheck);
          expect(calls.state.value.isMuted, isTrue);
          expect(input.notice, startsWith('Headset was unplugged'));
          expect(calls.microphone, isNull);
          calls.setMuted(false);
        }
      });
    });

    test('joining without the chosen microphone mutes', () {
      run(const VoiceSettings(microphoneId: 'gone'), (async) {
        join(async);
        expect(calls.state.value.isMuted, isTrue);
        expect(input.notice, startsWith('Your microphone was not connected'));
      });
    });

    test('a held key has to be pressed again after unplugging', () {
      run(talkKey.withMicrophone('m2'), (async) {
        join(async);
        watcher.hold(true);
        expect(calls.isMicrophoneOpen, isTrue);
        calls.microphoneList = [calls.microphoneList.first];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.isMicrophoneOpen, isFalse);
        expect(calls.state.value.isMuted, isFalse);
        watcher.hold(false);
        watcher.hold(true);
        expect(calls.isMicrophoneOpen, isTrue);
      });
    });

    test('says so when no microphone is left', () {
      run(headset, (async) {
        join(async);
        calls.microphoneList = const [];
        async.elapse(VoiceInput.deviceCheck);
        expect(input.notice, 'No microphone is connected, so you are muted.');
        calls.microphoneList = const [
          AudioDevice(id: 'm9', name: 'New microphone'),
        ];
        async.elapse(VoiceInput.deviceCheck);
        expect(calls.state.value.isMuted, isTrue);
      });
    });
  });

  test('leaving closes the microphone', () {
    run(talkKey, (async) {
      join(async);
      watcher.hold(true);
      calls.leave();
      async.flushMicrotasks();
      expect(calls.isMicrophoneOpen, isFalse);
      expect(calls.state.value.phase, CallPhase.idle);
    });
  });

  test('asks the desktop about the talk key when it is needed again', () {
    run(talkKey.withMode(VoiceMode.voiceActivation), (async) {
      input.change(talkKey);
      async.flushMicrotasks();
      expect(watcher.starts, 1);
      expect(watcher.watching, isNull, reason: 'there is no call');
    });
  });

  test('the talk key can be taken away', () {
    run(talkKey, (async) {
      join(async);
      input.change(talkKey.withTalkKey(null));
      async.flushMicrotasks();
      expect(watcher.watching, isNull);
      expect(input.keyResult, isNull);
      expect(saved.last.talkKey, isNull);
      expect(VoiceSettings.fromJson(saved.last.toJson()).talkKey, isNull);
    });
  });
}
