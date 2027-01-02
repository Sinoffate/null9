import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/comings_and_goings.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';

class FakePlayer implements TonePlayer {
  final played = <(Tone, String?)>[];
  final choices = <ToneChoice>[];

  @override
  Future<bool> play(Tone tone, ToneChoice choice, {String? speakerId}) async {
    played.add((tone, speakerId));
    choices.add(choice);
    return true;
  }

  @override
  OwnSounds get own => throw UnimplementedError();
}

void main() {
  late FakeCallService calls;
  late VoiceInput voice;
  late FakePlayer player;
  late List<Tone> beforeRun;
  late CallSounds sounds;
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );

  void run(void Function(FakeAsync time) body) => fakeAsync((time) {
    calls = FakeCallService();
    voice = voiceFor(calls);
    player = FakePlayer();
    sounds = CallSounds(voice: voice, player: player);
    voice.join(access);
    time.elapse(const Duration(seconds: 3));
    beforeRun = [for (final (tone, _) in player.played) tone];
    player.played.clear();
    player.choices.clear();
    body(time);
    sounds.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  List<Tone> played(FakeAsync time) {
    time.elapse(const Duration(seconds: 1));
    final tones = [for (final (tone, _) in player.played) tone];
    player.played.clear();
    return tones;
  }

  /// Changes who else is in the call.
  void show(
    List<String> others, {
    CallPhase phase = CallPhase.inCall,
    bool isDeafened = false,
    Set<String> gone = const {},
    List<String> withKeysOnly = const [],
  }) => calls.state.value = CallState(
    phase: phase,
    isMuted: isDeafened,
    isDeafened: isDeafened,
    gone: gone,
    people: [
      FakeCallService.me,
      for (final id in [...others, ...withKeysOnly])
        CallPerson(
          id: id,
          name: id,
          isMe: false,
          isMuted: false,
          isEncrypted: true,
          isConnected: !withKeysOnly.contains(id),
        ),
    ],
  );

  test('joining makes a sound once', () {
    run((time) {
      expect(beforeRun, [Tone.join]);
      expect(played(time), isEmpty);
      show(const [], phase: CallPhase.reconnecting);
      show(const []);
      expect(played(time), isEmpty, reason: 'a lost connection came back');
    });
  });

  test('a raised hand has a sound that can be turned off', () {
    run((time) {
      sounds.sayHandUp();
      expect(played(time), [Tone.hand]);
      expect(Tone.hand.minVolume, 0);
      sounds.sayKnock();
      expect(played(time), [Tone.knock]);
      expect(Tone.knock.minVolume, 0);
      show(const [], isDeafened: true);
      played(time);
      sounds.sayHandUp();
      expect(played(time), isEmpty, reason: 'they asked for silence');
    });
  });

  test('moving to another call makes the sound again', () {
    run((time) {
      calls.leave();
      time.flushMicrotasks();
      expect(played(time), isEmpty);
      voice.join(access);
      expect(played(time), [Tone.join]);
    });
  });

  test('people who are there already make no sound of their own', () {
    run((time) {
      calls.leave();
      time.flushMicrotasks();
      show(['ben', 'cem']);
      expect(played(time), [Tone.join]);
      show(['ben', 'cem', 'dee']);
      expect(played(time), isEmpty, reason: 'the list was still filling up');
    });
  });

  test('someone who leaves and is back at once is heard both times', () {
    run((time) {
      show(['ben']);
      expect(played(time), [Tone.arrive]);
      time.elapse(ComingsAndGoings.pause);
      // Their keys go a moment later than they do.
      show([], gone: {'ben'}, withKeysOnly: ['ben']);
      show([], gone: {'ben'});
      show(['ben']);
      expect(played(time), [Tone.depart, Tone.arrive]);
    });
  });

  test('several people who leave at once are one sound', () {
    run((time) {
      show(['ben', 'cem']);
      played(time);
      show(['cem'], gone: {'ben'});
      show([], gone: {'ben', 'cem'});
      expect(played(time), [Tone.depart]);
    });
  });

  test('someone who loses the connection leaves when they stay away', () {
    run((time) {
      show(['ben']);
      played(time);
      show([]);
      time.elapse(ComingsAndGoings.grace - const Duration(seconds: 2));
      expect(played(time), isEmpty);
      expect(played(time), [Tone.depart]);
      show(['ben']);
      expect(played(time), [Tone.arrive]);
    });
  });

  test('several people at once are one sound', () {
    run((time) {
      show(['ben', 'cem']);
      show(['ben', 'cem', 'dee']);
      expect(played(time), [Tone.arrive]);
      show(['ben', 'cem', 'dee', 'eli']);
      expect(played(time), isEmpty);
      time.elapse(ComingsAndGoings.pause);
      show(['ben', 'cem', 'dee', 'eli', 'fay']);
      expect(played(time), [Tone.arrive]);
    });
  });

  test('someone whose connection dropped is not new', () {
    run((time) {
      show(['ben']);
      time.elapse(const Duration(minutes: 1));
      player.played.clear();
      show([]);
      time.elapse(const Duration(seconds: 10));
      show(['ben']);
      expect(played(time), isEmpty);
    });
  });

  test('nobody is new after this device lost its connection', () {
    run((time) {
      show(['ben', 'cem']);
      time.elapse(const Duration(minutes: 1));
      player.played.clear();
      show([], phase: CallPhase.reconnecting);
      time.elapse(const Duration(minutes: 1));
      // They come back one by one.
      show(['ben']);
      time.elapse(const Duration(seconds: 5));
      show(['ben', 'cem']);
      expect(played(time), isEmpty);
      show(['ben', 'cem', 'dee']);
      expect(played(time), [Tone.arrive]);
    });
  });

  test('nobody is announced to someone who is deafened', () {
    run((time) {
      show([], isDeafened: true);
      expect(played(time), [Tone.deafen]);
      show(['ben'], isDeafened: true);
      show([], isDeafened: true, gone: {'ben'});
      expect(played(time), isEmpty);
    });
  });

  test('the sounds for joining stay when those for muting are off', () {
    run((time) {
      voice.change(voice.settings.withSounds(false));
      show(['ben']);
      expect(played(time), [Tone.arrive]);
    });
  });

  test('muting and unmuting sound different', () {
    run((time) {
      calls.setMuted(true);
      expect(played(time), [Tone.mute]);
      calls.setMuted(false);
      expect(played(time), [Tone.unmute]);
    });
  });

  test('deafening also mutes, but is one sound', () {
    run((time) {
      calls.setDeafened(true);
      expect(played(time), [Tone.deafen]);
      calls.setDeafened(false);
      expect(played(time), [Tone.undeafen]);
    });
  });

  test('says so when undeafening leaves the person muted', () {
    run((time) {
      calls.setMuted(true);
      played(time);
      calls.setDeafened(true);
      played(time);
      calls.setDeafened(false);
      expect(played(time), [Tone.undeafen, Tone.mute]);
    });
  });

  test('leaving while muted makes no sound', () {
    run((time) {
      calls.setMuted(true);
      played(time);
      calls.leave();
      expect(played(time), isEmpty);
    });
  });

  test('plays on the chosen speaker', () {
    run((time) {
      voice.change(voice.settings.withSpeaker('headphones'));
      calls.setMuted(true);
      time.elapse(const Duration(seconds: 1));
      expect(player.played, [(Tone.mute, 'headphones')]);
      player.played.clear();
      voice.change(voice.settings.withSoundsSpeaker('s1'));
      calls.setMuted(false);
      time.elapse(const Duration(seconds: 1));
      expect(player.played, [(Tone.unmute, 's1')]);
    });
  });

  test('uses the choice for each sound', () {
    run((time) {
      const loudBells = ToneChoice(style: ToneStyle.bells, volume: 1);
      voice.change(voice.settings.withTones({Tone.mute: loudBells}));
      calls.setMuted(true);
      time.elapse(const Duration(seconds: 1));
      calls.setMuted(false);
      time.elapse(const Duration(seconds: 1));
      expect(player.choices, [loudBells, const ToneChoice()]);
    });
  });

  test('stays quiet when the person turned the sounds off', () {
    run((time) {
      voice.change(voice.settings.withSounds(false));
      calls.setMuted(true);
      expect(played(time), isEmpty);
    });
  });

  test('tells whether a hotkey counted, also while deafened', () {
    run((time) {
      sounds.counted(worked: true);
      expect(played(time), [Tone.counted]);
      show([], isDeafened: true);
      played(time);
      sounds.counted(worked: false);
      expect(played(time), [Tone.notCounted]);
    });
  });

  group('the button on a headset', () {
    late FakePlayer headset;

    void press(
      void Function(FakeAsync time, CallSounds sounds) body, {
      bool hasSounds = true,
    }) => fakeAsync((time) {
      calls = FakeCallService();
      voice = voiceFor(calls, settings: VoiceSettings(sounds: hasSounds));
      headset = FakePlayer();
      final sounds = CallSounds(
        voice: voice,
        player: null,
        headsetPlayer: headset,
      );
      calls.state.value = const CallState(phase: CallPhase.inCall);
      time.elapse(const Duration(seconds: 3));
      headset.played.clear();
      body(time, sounds);
      sounds.dispose();
      voice.dispose();
      time.flushMicrotasks();
    });

    List<Tone> heard(FakeAsync time) {
      time.elapse(const Duration(seconds: 1));
      final tones = [for (final (tone, _) in headset.played) tone];
      headset.played.clear();
      return tones;
    }

    test('always gives one sound, also on a phone and with sounds off', () {
      press((time, sounds) {
        sounds.withHeadsetSign(() => calls.setMuted(true));
        expect(heard(time), [Tone.mute]);
        sounds.withHeadsetSign(() => calls.setMuted(false));
        expect(heard(time), [Tone.unmute]);
        // Another way of muting stays silent.
        calls.setMuted(true);
        expect(heard(time), isEmpty);
      }, hasSounds: false);
    });

    test('gives the sound for muted when a moderator muted the person', () {
      press((time, sounds) {
        sounds.withHeadsetSign(null);
        expect(heard(time), [Tone.mute]);
      });
    });

    test('says that the microphone stayed closed when opening it failed', () {
      press((time, sounds) {
        calls.setMuted(true);
        heard(time);
        sounds.withHeadsetSign(() async {});
        expect(heard(time), [Tone.mute]);
      });
    });
  });
}
