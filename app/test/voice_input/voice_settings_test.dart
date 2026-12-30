import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/voice_input/voice_settings.dart';

void main() {
  test('settings survive being saved', () {
    const settings = VoiceSettings(
      microphoneId: 'mic',
      speakerId: 'speaker',
      mode: VoiceMode.pushToTalk,
      threshold: 0.3,
      talkKey: HoldButton.back,
      pressesOnce: true,
      noise: NoiseSuppression.off,
    );
    final json = jsonDecode(jsonEncode(settings.toJson()));
    final read = VoiceSettings.fromJson(json as Map<String, Object?>);
    expect(read.toJson(), settings.toJson());
    expect(read.talkKey, HoldButton.back);
    expect(read.pressesOnce, isTrue);
  });

  test('anything unreadable gets its default', () {
    final read = VoiceSettings.fromJson(const {
      'microphone': 3,
      'mode': 'shouting',
      'threshold': 7,
      'talkKey': 'no-such-key',
      'pressesOnce': 'often',
      'noise': 'loud',
    });
    expect(read.toJson(), const VoiceSettings().toJson());
  });

  test('each sound keeps its own choice', () {
    final tones = {
      Tone.mute: const ToneChoice(style: ToneStyle.mallet, volume: 0.3),
      Tone.undeafen: ToneChoice(
        file: OwnSound(id: 'b' * 64, name: 'x.wav'),
      ),
    };
    final saved = jsonEncode(const VoiceSettings().withTones(tones).toJson());
    final json = jsonDecode(saved) as Map<String, Object?>;
    expect(VoiceSettings.fromJson(json).tones, tones);
    const off = ToneChoice(volume: 0);
    final quiet = VoiceSettings.fromJson(
      const VoiceSettings().withTones({
        for (final tone in Tone.values) tone: off,
      }).toJson(),
    ).tones;
    expect(quiet[Tone.arrive]!.volume, 0);
    expect(quiet[Tone.join]!.volume, 0);
    expect(quiet[Tone.unmute]!.volume, 0.1, reason: 'never silent');
    expect(VoiceSettings.fromJson({...json, 'tones': 7}).tones, isEmpty);
  });

  test('the volume of join sounds is kept, and damage gives the usual one', () {
    double read(Object? saved) =>
        VoiceSettings.fromJson({'joinSounds': saved}).joinSounds;
    final json = const VoiceSettings().withJoinSounds(0).toJson();
    expect(VoiceSettings.fromJson(json).joinSounds, 0);
    for (final damaged in [null, 'x', -1, 2, double.nan]) {
      expect(read(damaged), 0.5);
    }
  });

  test('the volume of moods is kept, and damage gives the usual one', () {
    final json = const VoiceSettings().withMoods(0).toJson();
    expect(VoiceSettings.fromJson(json).moods, 0);
    for (final damaged in [null, 'x', -1, 2, double.nan]) {
      expect(
        VoiceSettings.fromJson({'moods': damaged}).moods,
        const VoiceSettings().moods,
      );
    }
  });

  test(
    'a quiet voice opens the microphone, and the noise of a room does not',
    () {
      // Measured in calls: docs/voice-settings.md.
      final threshold = const VoiceSettings().threshold;
      expect(threshold, lessThan(0.03));
      expect(threshold, greaterThan(0.01));
    },
  );

  test('the first default gives way to the new one, but a choice stays', () {
    double read(Map<String, Object?> json) =>
        VoiceSettings.fromJson(json).threshold;
    // Versions before this one saved it with any other choice.
    expect(read(const {'threshold': 0.05}), const VoiceSettings().threshold);
    expect(read(const {'threshold': 0.12}), 0.12);
    final chosen = const VoiceSettings().withThreshold(0.05).toJson();
    expect(read(chosen), 0.05);
  });
}
