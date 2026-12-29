import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/comings_and_goings.dart';
import 'package:null9/sounds/join_sounds.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/voice_input/voice_input.dart';

import '../fake_call_service.dart';
import '../fake_null9_api.dart';
import '../fake_voice.dart';
import 'fake_sound_player.dart';

class _Tones implements TonePlayer {
  final played = <Tone>[];

  @override
  Future<bool> play(Tone tone, ToneChoice choice, {String? speakerId}) async {
    played.add(tone);
    return true;
  }

  @override
  OwnSounds get own => throw UnimplementedError();
}

void main() {
  group('the samples', () {
    test('survive the way over the server', () {
      final samples = Int16List.fromList([0, 1, -1, 32767, -32768]);
      final bytes = joinSoundToBytes(samples);
      expect(bytes.take(4), [0, 0, 1, 0], reason: 'the low byte is first');
      expect(joinSoundFromBytes(bytes), samples);
    });

    test('are refused when they are no sound, or too long', () {
      expect(joinSoundFromBytes(Uint8List(0)), isNull);
      expect(joinSoundFromBytes(Uint8List(3)), isNull);
      expect(joinSoundFromBytes(Uint8List(maxJoinSoundBytes)), isNotNull);
      expect(joinSoundFromBytes(Uint8List(maxJoinSoundBytes + 2)), isNull);
    });

    test('are made quieter if they are too loud, and never louder', () {
      Int16List noise(int loudness) => Int16List.fromList([
        for (var i = 0; i < toneRate; i++) i.isEven ? loudness : -loudness,
      ]);
      expect(tamed(noise(32767)).reduce(max), closeTo(0.2 * 32768, 2));
      expect(tamed(noise(1000)), noise(1000));
      // One loud moment in a quiet sound counts too.
      final sudden = noise(100)..setRange(9600, 14400, noise(32767));
      expect(tamed(sudden).reduce(max), closeTo(0.2 * 32768, 2));
    });
  });

  test('a sound is loaded once, and again after that failed', () async {
    final api = FakeNull9Api();
    final sounds = LoadedJoinSounds(api);
    await expectLater(sounds.load('a'), throwsA(isA<ApiException>()));
    api.joinSounds['a'] = Uint8List(3);
    await expectLater(sounds.load('a'), throwsA(isA<ApiException>()));
    api.joinSounds['a'] = Uint8List(4);
    expect(await sounds.load('a'), hasLength(2));
    await sounds.load('a');
    expect(api.log.where((line) => line == 'join sound a'), hasLength(3));
  });

  group('in a call', () {
    late FakeCallService calls;
    late VoiceInput voice;
    late _Tones tones;
    late FakeSoundPlayer player;
    late Map<String, LoadJoinSound> sounds;
    final access = CallAccess.parse(
      server: 'ws://127.0.0.1:7880',
      token: 'a.b.c',
      testKey: 'a key for this test',
    );
    final myId = FakeCallService.me.userId;

    LoadJoinSound sound(int sample) =>
        () async => Int16List.fromList([sample]);

    void run(
      void Function(FakeAsync time) body, {
      Map<String, LoadJoinSound> of = const {},
      bool isPhone = false,
    }) => fakeAsync((time) {
      calls = FakeCallService();
      voice = voiceFor(calls);
      tones = _Tones();
      player = FakeSoundPlayer();
      sounds = {...of};
      final heard = CallSounds(
        voice: voice,
        player: isPhone ? null : tones,
        joinSounds: JoinSounds(player: player, soundOf: (id) => sounds[id]),
      );
      voice.join(access);
      time.elapse(const Duration(seconds: 3));
      body(time);
      heard.dispose();
      voice.dispose();
      time.flushMicrotasks();
    });

    void show(
      List<String> others, {
      bool isDeafened = false,
      Set<String> gone = const {},
      double volume = 1,
    }) => calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMuted: isDeafened,
      isDeafened: isDeafened,
      gone: gone,
      people: [
        FakeCallService.me,
        for (final id in others)
          CallPerson(
            id: id,
            name: id,
            isMe: false,
            isMuted: false,
            isEncrypted: true,
            volume: volume,
          ),
      ],
    );

    test('the person hears their own in place of the usual sound', () {
      run((time) {
        expect(tones.played, isEmpty);
        expect(player.started.single.samples, [500], reason: 'half as loud');
      }, of: {myId: sound(1000)});
    });

    test('everyone else hears it when they join', () {
      run((time) {
        tones.played.clear();
        voice.change(voice.settings.withSpeaker('headphones'));
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started.single.samples, [500]);
        expect(player.started.single.speakerId, 'headphones');
        player.started.single.end();
        time.elapse(ComingsAndGoings.pause);
        show(['ben:1', 'cem:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, hasLength(1));
        expect(tones.played, [Tone.arrive], reason: 'Cem has none');
      }, of: {'ben': sound(1000)});
    });

    test('someone who was there already is not heard', () {
      run((time) {
        calls.leave();
        time.flushMicrotasks();
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, isEmpty);
      }, of: {'ben': sound(1000)});
    });

    test('two at once are one sound', () {
      run((time) {
        tones.played.clear();
        show(['ben:1', 'cem:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, hasLength(1));
        expect(tones.played, isEmpty);
      }, of: {'ben': sound(1000), 'cem': sound(2000)});
    });

    test('it ends when they leave, on deafening, and with the call', () {
      run((time) {
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        show([], gone: {'ben:1'});
        expect(player.started.last.isStopped, isTrue);

        time.elapse(const Duration(seconds: 3));
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, hasLength(2));
        show(['ben:1'], isDeafened: true);
        expect(player.started.last.isStopped, isTrue);

        show([], isDeafened: true, gone: {'ben:1'});
        time.elapse(const Duration(seconds: 3));
        show(['ben:1'], isDeafened: true);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, hasLength(2), reason: 'they want silence');

        show([], gone: {'ben:1'});
        time.elapse(const Duration(seconds: 3));
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, hasLength(3));
        calls.leave();
        time.flushMicrotasks();
        expect(player.started.last.isStopped, isTrue);
      }, of: {'ben': sound(1000)});
    });

    test('turned off, the usual sound plays instead', () {
      run((time) {
        tones.played.clear();
        voice.change(voice.settings.withJoinSounds(0));
        show(['ben:1']);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, isEmpty);
        expect(tones.played, [Tone.arrive]);
      }, of: {'ben': sound(1000)});
    });

    test('someone who was silenced in the call brings no sound', () {
      run((time) {
        show(['ben:1'], volume: 0);
        time.elapse(const Duration(seconds: 1));
        expect(player.started, isEmpty);
      }, of: {'ben': sound(1000)});
    });

    test('a sound that is late or gone gives way to the usual one', () {
      run(
        (time) {
          tones.played.clear();
          show(['ben:1']);
          time.elapse(const Duration(seconds: 1));
          expect(tones.played, [Tone.arrive]);
          time.elapse(const Duration(seconds: 3));
          show(['ben:1', 'cem:1']);
          time.elapse(JoinSounds.patience);
          expect(tones.played, [Tone.arrive, Tone.arrive]);
          time.elapse(const Duration(minutes: 1));
          expect(player.started, isEmpty);
        },
        of: {
          'ben': () async =>
              throw const ApiException(ApiProblem.notFound, 'Not found.'),
          'cem': () =>
              Future.delayed(const Duration(seconds: 10), () => Int16List(1)),
        },
      );
    });

    test('a phone has only these', () {
      run(
        (time) {
          show(['ben:1', 'cem:1']);
          time.elapse(const Duration(seconds: 1));
          calls.setMuted(true);
          time.elapse(const Duration(seconds: 1));
          expect(player.started, hasLength(1));
        },
        of: {'ben': sound(1000)},
        isPhone: true,
      );
    });
  });
}
