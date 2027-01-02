import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/noise_removal.dart';
import '../sound_packs/pack_in_use.dart';
import '../sounds/tone_choice.dart';
import '../sounds/tones.dart';

/// What opens the microphone during a call.
enum VoiceMode { voiceActivation, pushToTalk }

/// A person's microphone choices. They stay on this device.
@immutable
class VoiceSettings {
  const VoiceSettings({
    this.microphoneId,
    this.speakerId,
    this.soundsSpeakerId,
    this.streamsSpeakerId,
    this.mode = VoiceMode.voiceActivation,
    this.threshold = 0.02,
    this.talkKey,
    this.pressesOnce = false,
    this.noise = NoiseSuppression.strong,
    this.sounds = true,
    this.tones = const {},
    this.pack,
    this.joinSounds = 0.5,
    this.evenVoices = false,
    this.microphoneAlerts = true,
  });

  /// Reads saved settings. Anything missing or unreadable gets its default, so a
  /// damaged file never keeps someone out of a call.
  factory VoiceSettings.fromJson(Map<String, Object?> json) {
    const defaults = VoiceSettings();
    // Earlier versions saved their default, 0.05, along with any other choice. It was too
    // high for quiet microphones.
    final threshold =
        json['opensAt'] ??
        (json['threshold'] == 0.05 ? null : json['threshold']);
    final talkKey = json['talkKey'];
    final tones = json['tones'];
    final joinSounds = json['joinSounds'];
    return VoiceSettings(
      microphoneId: _text(json['microphone']),
      speakerId: _text(json['speaker']),
      soundsSpeakerId: _text(json['soundsSpeaker']),
      streamsSpeakerId: _text(json['streamsSpeaker']),
      mode: VoiceMode.values.asNameMap()[json['mode']] ?? defaults.mode,
      threshold: threshold is num && threshold >= 0 && threshold <= 1
          ? threshold.toDouble()
          : defaults.threshold,
      talkKey: talkKey is String ? HoldTrigger.fromId(talkKey) : null,
      pressesOnce: json['pressesOnce'] == true,
      noise:
          NoiseSuppression.values.asNameMap()[json['noise']] ?? defaults.noise,
      sounds: json['sounds'] != false,
      tones: {
        if (tones is Map)
          for (final tone in Tone.values)
            if (tones[tone.name] case final choice?)
              tone: ToneChoice.fromJson(tone, choice),
      },
      pack: PackInUse.fromJson(json['pack']),
      joinSounds: joinSounds is num && joinSounds >= 0 && joinSounds <= 1
          ? joinSounds.toDouble()
          : defaults.joinSounds,
      evenVoices: json['evenVoices'] == true,
      microphoneAlerts: json['microphoneAlerts'] != false,
    );
  }

  static String? _text(Object? value) => value is String ? value : null;

  /// Null means the system's own choice.
  final String? microphoneId;
  final String? speakerId;

  /// Where Null9's own sounds go. Null means the speaker of the call. See
  /// `VoiceInput.speakerForSounds`.
  final String? soundsSpeakerId;

  /// Where streams and the soundboard go. Null means the speaker of the call.
  final String? streamsSpeakerId;
  final VoiceMode mode;

  /// How loud the microphone must be to open in voice activation, from 0 to 1.
  final double threshold;

  /// Null until the person picks one. Push to talk stays closed without it.
  final HoldTrigger? talkKey;

  /// Whether the button on the screen opens the microphone with one press and closes it
  /// with the next, for people who can't hold it.
  final bool pressesOnce;

  /// How to take background noise out of the microphone.
  final NoiseSuppression noise;

  /// Whether muting and deafening make a sound that only this person hears. The sounds for
  /// joining are turned off by their volume.
  final bool sounds;

  /// The person's own choices among the sounds of a call. The others are as they came.
  final Map<Tone, ToneChoice> tones;

  /// The sound pack that the person used last. [tones] says what is left of it.
  final PackInUse? pack;

  /// How loud the sounds are that people chose for everyone to hear when they join, from 0,
  /// which is off, to 1.
  final double joinSounds;

  /// Whether to bring loud and quiet people closer to the same volume.
  final bool evenVoices;

  /// Whether to say so when others may hear this person badly.
  final bool microphoneAlerts;

  VoiceSettings withMicrophone(String? id) => _copy(microphoneId: () => id);
  VoiceSettings withSpeaker(String? id) => _copy(speakerId: () => id);
  VoiceSettings withSoundsSpeaker(String? id) =>
      _copy(soundsSpeakerId: () => id);
  VoiceSettings withStreamsSpeaker(String? id) =>
      _copy(streamsSpeakerId: () => id);
  VoiceSettings withMode(VoiceMode mode) => _copy(mode: mode);
  VoiceSettings withThreshold(double threshold) => _copy(threshold: threshold);
  VoiceSettings withTalkKey(HoldTrigger? key) => _copy(talkKey: () => key);
  VoiceSettings withPressesOnce(bool pressesOnce) =>
      _copy(pressesOnce: pressesOnce);
  VoiceSettings withNoise(NoiseSuppression noise) => _copy(noise: noise);
  VoiceSettings withSounds(bool sounds) => _copy(sounds: sounds);
  VoiceSettings withTones(Map<Tone, ToneChoice> tones) => _copy(tones: tones);
  VoiceSettings withPack(PackInUse? pack, Map<Tone, ToneChoice> tones) =>
      _copy(pack: () => pack, tones: tones);
  VoiceSettings withJoinSounds(double volume) => _copy(joinSounds: volume);
  VoiceSettings withEvenVoices(bool evenVoices) =>
      _copy(evenVoices: evenVoices);
  VoiceSettings withMicrophoneAlerts(bool alerts) =>
      _copy(microphoneAlerts: alerts);

  // Some are functions, because null means something for them.
  VoiceSettings _copy({
    String? Function()? microphoneId,
    String? Function()? speakerId,
    String? Function()? soundsSpeakerId,
    String? Function()? streamsSpeakerId,
    VoiceMode? mode,
    double? threshold,
    HoldTrigger? Function()? talkKey,
    bool? pressesOnce,
    NoiseSuppression? noise,
    bool? sounds,
    Map<Tone, ToneChoice>? tones,
    PackInUse? Function()? pack,
    double? joinSounds,
    bool? evenVoices,
    bool? microphoneAlerts,
  }) => VoiceSettings(
    microphoneId: microphoneId == null ? this.microphoneId : microphoneId(),
    speakerId: speakerId == null ? this.speakerId : speakerId(),
    soundsSpeakerId: soundsSpeakerId == null
        ? this.soundsSpeakerId
        : soundsSpeakerId(),
    streamsSpeakerId: streamsSpeakerId == null
        ? this.streamsSpeakerId
        : streamsSpeakerId(),
    mode: mode ?? this.mode,
    threshold: threshold ?? this.threshold,
    talkKey: talkKey == null ? this.talkKey : talkKey(),
    pressesOnce: pressesOnce ?? this.pressesOnce,
    noise: noise ?? this.noise,
    sounds: sounds ?? this.sounds,
    tones: tones ?? this.tones,
    pack: pack == null ? this.pack : pack(),
    joinSounds: joinSounds ?? this.joinSounds,
    evenVoices: evenVoices ?? this.evenVoices,
    microphoneAlerts: microphoneAlerts ?? this.microphoneAlerts,
  );

  Map<String, Object?> toJson() => {
    'microphone': microphoneId,
    'speaker': speakerId,
    'soundsSpeaker': ?soundsSpeakerId,
    'streamsSpeaker': ?streamsSpeakerId,
    'mode': mode.name,
    'opensAt': threshold,
    'talkKey': talkKey?.id,
    'pressesOnce': pressesOnce,
    'noise': noise.name,
    'sounds': sounds,
    'tones': {
      for (final MapEntry(:key, :value) in tones.entries)
        key.name: value.toJson(),
    },
    'pack': ?pack?.toJson(),
    'joinSounds': joinSounds,
    'evenVoices': evenVoices,
    'microphoneAlerts': microphoneAlerts,
  };
}
