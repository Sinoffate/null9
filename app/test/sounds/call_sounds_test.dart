import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/voice_input/voice_input.dart';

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
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );

  void run(void Function(FakeAsync time) body) => fakeAsync((time) {
    calls = FakeCallService();
    voice = voiceFor(calls);
    player = FakePlayer();
    final sounds = CallSounds(voice: voice, player: player);
    voice.join(access);
    time.elapse(const Duration(seconds: 1));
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

  test('joining makes no sound', () {
    run((time) => expect(played(time), isEmpty));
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
}
