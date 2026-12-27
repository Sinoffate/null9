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
      Tone.mute: const ToneChoice(style: ToneStyle.soft, volume: 0.3),
      Tone.undeafen: ToneChoice(
        file: OwnSound(id: 'b' * 64, name: 'x.wav'),
      ),
    };
    final saved = jsonEncode(const VoiceSettings().withTones(tones).toJson());
    final json = jsonDecode(saved) as Map<String, Object?>;
    expect(VoiceSettings.fromJson(json).tones, tones);
    expect(VoiceSettings.fromJson({...json, 'tones': 7}).tones, isEmpty);
  });
}
