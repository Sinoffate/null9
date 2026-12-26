import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/noise_removal.dart';

/// What opens the microphone during a call.
enum VoiceMode { voiceActivation, pushToTalk }

/// A person's microphone choices. They stay on this device.
@immutable
class VoiceSettings {
  const VoiceSettings({
    this.microphoneId,
    this.speakerId,
    this.mode = VoiceMode.voiceActivation,
    this.threshold = 0.05,
    this.talkKey,
    this.noise = NoiseSuppression.strong,
    this.sounds = true,
  });

  /// Reads saved settings. Anything missing or unreadable gets its default, so a
  /// damaged file never keeps someone out of a call.
  factory VoiceSettings.fromJson(Map<String, Object?> json) {
    const defaults = VoiceSettings();
    final threshold = json['threshold'];
    final talkKey = json['talkKey'];
    return VoiceSettings(
      microphoneId: _text(json['microphone']),
      speakerId: _text(json['speaker']),
      mode: VoiceMode.values.asNameMap()[json['mode']] ?? defaults.mode,
      threshold: threshold is num && threshold >= 0 && threshold <= 1
          ? threshold.toDouble()
          : defaults.threshold,
      talkKey: talkKey is String ? HoldTrigger.fromId(talkKey) : null,
      noise:
          NoiseSuppression.values.asNameMap()[json['noise']] ?? defaults.noise,
      sounds: json['sounds'] != false,
    );
  }

  static String? _text(Object? value) => value is String ? value : null;

  /// Null means the system's own choice.
  final String? microphoneId;
  final String? speakerId;
  final VoiceMode mode;

  /// How loud the microphone must be to open in voice activation, from 0 to 1.
  final double threshold;

  /// Null until the person picks one. Push to talk stays closed without it.
  final HoldTrigger? talkKey;

  /// How to take background noise out of the microphone.
  final NoiseSuppression noise;

  /// Whether muting and deafening make a sound that only this person hears.
  final bool sounds;

  VoiceSettings withMicrophone(String? id) => _copy(microphoneId: () => id);
  VoiceSettings withSpeaker(String? id) => _copy(speakerId: () => id);
  VoiceSettings withMode(VoiceMode mode) => _copy(mode: mode);
  VoiceSettings withThreshold(double threshold) => _copy(threshold: threshold);
  VoiceSettings withTalkKey(HoldTrigger? key) => _copy(talkKey: () => key);
  VoiceSettings withNoise(NoiseSuppression noise) => _copy(noise: noise);
  VoiceSettings withSounds(bool sounds) => _copy(sounds: sounds);

  // Some are functions, because null means something for them.
  VoiceSettings _copy({
    String? Function()? microphoneId,
    String? Function()? speakerId,
    VoiceMode? mode,
    double? threshold,
    HoldTrigger? Function()? talkKey,
    NoiseSuppression? noise,
    bool? sounds,
  }) => VoiceSettings(
    microphoneId: microphoneId == null ? this.microphoneId : microphoneId(),
    speakerId: speakerId == null ? this.speakerId : speakerId(),
    mode: mode ?? this.mode,
    threshold: threshold ?? this.threshold,
    talkKey: talkKey == null ? this.talkKey : talkKey(),
    noise: noise ?? this.noise,
    sounds: sounds ?? this.sounds,
  );

  Map<String, Object?> toJson() => {
    'microphone': microphoneId,
    'speaker': speakerId,
    'mode': mode.name,
    'threshold': threshold,
    'talkKey': talkKey?.id,
    'noise': noise.name,
    'sounds': sounds,
  };
}
