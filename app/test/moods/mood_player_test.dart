import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/moods/mood_output.dart';
import 'package:null9/moods/mood_player.dart';
import 'package:null9/moods/moods.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';

class _Output implements MoodOutput {
  final started = <_Playback>[];

  /// The ones that still play.
  List<_Playback> get playing => [
    for (final one in started)
      if (!one.isStopped && !one._done.isCompleted) one,
  ];

  @override
  MoodPlayback start(Mood mood, {required double volume, String? speakerId}) {
    final playback = _Playback(mood, volume, speakerId);
    started.add(playback);
    return playback;
  }
}

class _Playback implements MoodPlayback {
  _Playback(this.mood, this.volume, this.speakerId);

  final Mood mood;
  final String? speakerId;
  final _done = Completer<void>();
  bool isStopped = false;

  @override
  double volume;

  @override
  Future<void> get done => _done.future;

  /// The speaker is gone.
  void fail() => _done.complete();

  @override
  void stop() => isStopped = true;
}

void main() {
  late FakeCallService calls;
  late VoiceInput voice;
  late _Output output;
  late MoodPlayer player;

  void show({
    CallPhase phase = CallPhase.inCall,
    bool isDeafened = false,
    bool otherTalks = false,
    double otherVolume = 1,
    bool iTalk = false,
  }) => calls.state.value = CallState(
    phase: phase,
    isDeafened: isDeafened,
    people: [
      CallPerson(
        id: 'me:1',
        name: 'Me',
        isMe: true,
        isMuted: false,
        isEncrypted: true,
        isTalking: iTalk,
      ),
      CallPerson(
        id: 'kai:1',
        name: 'Kai',
        isMe: false,
        isMuted: false,
        isEncrypted: true,
        isTalking: otherTalks,
        volume: otherVolume,
      ),
    ],
  );

  void run(
    void Function(FakeAsync time) body, {
    VoiceSettings settings = const VoiceSettings(moods: 0.5),
  }) => fakeAsync((time) {
    calls = FakeCallService();
    voice = voiceFor(calls, settings: settings);
    output = _Output();
    player = MoodPlayer(voice: voice, output: output);
    body(time);
    player.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  test('plays only in a call whose channel has a mood', () {
    run((time) {
      player.mood = Mood.rain;
      expect(output.started, isEmpty);
      show(phase: CallPhase.joining);
      expect(output.started, isEmpty);
      show();
      expect(output.playing.single.mood, Mood.rain);
      expect(output.playing.single.volume, 0.5);
      // A short loss of the connection changes nothing.
      show(phase: CallPhase.reconnecting);
      expect(output.started, hasLength(1));
      show(phase: CallPhase.idle);
      expect(output.playing, isEmpty);
    });
  });

  test('changes with the mood of the channel', () {
    run((time) {
      show();
      expect(output.started, isEmpty);
      player.mood = Mood.rain;
      player.mood = Mood.rain;
      expect(output.started, hasLength(1));
      player.mood = Mood.tavern;
      expect(output.playing.single.mood, Mood.tavern);
      player.mood = null;
      expect(output.playing, isEmpty);
    });
  });

  test('gets quieter while someone speaks, and waits before it comes back', () {
    run((time) {
      show();
      player.mood = Mood.rain;
      final rain = output.playing.single;
      show(otherTalks: true);
      const quiet = 0.5 * MoodPlayer.whileSpeaking;
      expect(rain.volume, quiet);
      show();
      time.elapse(MoodPlayer.pause ~/ 2);
      expect(rain.volume, quiet);
      // They go on after a breath.
      show(otherTalks: true);
      time.elapse(MoodPlayer.pause * 2);
      expect(rain.volume, quiet);
      show();
      time.elapse(MoodPlayer.pause);
      expect(rain.volume, 0.5);
    });
  });

  test('also gets quieter while this person speaks', () {
    run((time) {
      show(iTalk: true);
      player.mood = Mood.rain;
      expect(output.playing.single.volume, 0.5 * MoodPlayer.whileSpeaking);
    });
  });

  test('ignores someone whom this person does not hear', () {
    run((time) {
      show(otherTalks: true, otherVolume: 0);
      player.mood = Mood.rain;
      expect(output.playing.single.volume, 0.5);
    });
  });

  test('is silent for someone who is deafened', () {
    run((time) {
      show();
      player.mood = Mood.rain;
      show(isDeafened: true);
      expect(output.playing, isEmpty);
      show();
      expect(output.playing, hasLength(1));
    });
  });

  test('follows the volume that the person chose, and can be off', () {
    run((time) {
      show();
      player.mood = Mood.rain;
      voice.change(voice.settings.withMoods(0.8));
      expect(output.started.single.volume, 0.8);
      voice.change(voice.settings.withMoods(0));
      expect(output.playing, isEmpty);
      voice.change(voice.settings.withMoods(0.2));
      expect(output.playing.single.volume, 0.2);
    });
  });

  test('moves to another speaker', () {
    run((time) {
      show();
      player.mood = Mood.rain;
      voice.change(voice.settings.withSpeaker('headset'));
      expect(output.playing.single.speakerId, 'headset');
    });
  });

  test('tries again when the speaker is gone, less and less often', () {
    run((time) {
      show();
      player.mood = Mood.rain;
      for (final (n, wait) in const [5, 10, 20].indexed) {
        output.playing.single.fail();
        time.elapse(Duration(seconds: wait - 1));
        expect(output.playing, isEmpty, reason: 'try $n');
        time.elapse(const Duration(seconds: 1));
        expect(output.playing, hasLength(1), reason: 'try $n');
      }
      // After the call, nothing is left to try.
      output.playing.single.fail();
      time.flushMicrotasks();
      show(phase: CallPhase.idle);
      time.elapse(const Duration(minutes: 5));
      expect(output.playing, isEmpty);
    });
  });
}
