import 'package:voice_cleaner/voice_cleaner.dart';

import 'microphone_use.dart';

export 'package:voice_cleaner/voice_cleaner.dart' show VoiceCleaner;

enum NoiseSuppression {
  off,

  /// The one inside WebRTC. It costs almost nothing, and leaves more noise.
  builtIn,

  /// DeepFilterNet3. [builtIn] takes its place where it does not run.
  strong,
}

/// Decides what takes noise out of the microphone.
class NoiseRemoval {
  NoiseRemoval(this.cleaner, {MicrophoneUse? use})
    : _use = use ?? MicrophoneUse.shared;

  final VoiceCleaner cleaner;
  final MicrophoneUse _use;

  NoiseSuppression choice = NoiseSuppression.strong;

  /// The call is for music, which both ways of removing noise would damage.
  bool isForMusic = false;

  /// The person talks softly, and [NoiseSuppression.strong] would take that for noise. Who
  /// keeps the noise goes on keeping it.
  bool isForSoftVoice = false;

  /// What [choice] comes to.
  NoiseSuppression get inUse => switch (choice) {
    _ when isForMusic => NoiseSuppression.off,
    NoiseSuppression.strong when isForSoftVoice => NoiseSuppression.builtIn,
    _ => choice,
  };

  /// Call this before the microphone opens, and after changing [choice], [isForMusic] or
  /// [isForSoftVoice] in a call.
  void start() {
    cleaner.stop();
    if (inUse == NoiseSuppression.strong && cleaner.isSupported) {
      cleaner.start();
      _use.tell();
    }
  }

  void stop() => cleaner.stop();

  /// Whether WebRTC's own suppression should run. Never together with the strong one,
  /// because cleaning a voice twice harms it.
  bool get isBuiltIn => switch (inUse) {
    NoiseSuppression.off => false,
    NoiseSuppression.builtIn => true,
    NoiseSuppression.strong => switch (cleaner.status) {
      CleanerStatus.starting || CleanerStatus.cleaning => false,
      _ => true,
    },
  };
}
