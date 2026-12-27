import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'pulse_audio.dart';
import 'tones.dart';
import 'windows_audio.dart';

/// Plays a sound to the person only. It takes no part in the call.
abstract interface class SoundPlayer {
  /// Null where Null9 can't play one. Phones have no hotkeys, so people see the call there.
  static SoundPlayer? forThisSystem() =>
      Platform.isLinux || Platform.isWindows ? const _SystemPlayer() : null;

  /// Plays [samples], one channel at [toneRate], on the speaker that the call calls [speakerId], or on the system's own
  /// choice if that is null or gone. Never throws: a missing sound must not break a call.
  Future<void> play(Int16List samples, {String? speakerId});
}

class _SystemPlayer implements SoundPlayer {
  const _SystemPlayer();

  @override
  Future<void> play(Int16List samples, {String? speakerId}) async {
    try {
      // The system's functions wait until the sound has ended.
      await Isolate.run(
        () => Platform.isWindows
            ? playOnWindows(samples, toneRate, speakerId)
            : playOnPulseAudio(samples, toneRate, speakerId),
      );
    } on Object {
      // There is no speaker, or no sound system.
    }
  }
}
