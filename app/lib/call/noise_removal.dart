import 'package:voice_cleaner/voice_cleaner.dart';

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
  NoiseRemoval(this.cleaner);

  final VoiceCleaner cleaner;

  NoiseSuppression choice = NoiseSuppression.strong;

  /// Call this before the microphone opens, and after changing [choice] in a call.
  void start() {
    cleaner.stop();
    if (choice == NoiseSuppression.strong && cleaner.isSupported) {
      cleaner.start();
    }
  }

  void stop() => cleaner.stop();

  /// Whether WebRTC's own suppression should run. Never together with the strong one,
  /// because cleaning a voice twice harms it.
  bool get isBuiltIn => switch (choice) {
    NoiseSuppression.off => false,
    NoiseSuppression.builtIn => true,
    NoiseSuppression.strong => switch (cleaner.status) {
      CleanerStatus.starting || CleanerStatus.cleaning => false,
      _ => true,
    },
  };
}
