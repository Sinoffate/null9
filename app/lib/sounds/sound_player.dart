import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'phone_tones.dart';
import 'pulse_audio.dart';
import 'tones.dart';
import 'windows_audio.dart';

/// Plays a sound to the person only. It takes no part in the call.
abstract interface class SoundPlayer {
  /// Null where Null9 can't play one. Phones have no hotkeys, so people see the call there.
  static SoundPlayer? forThisSystem() =>
      Platform.isLinux || Platform.isWindows ? const _SystemPlayer() : null;

  /// Also plays on phones, for what other people want heard.
  static SoundPlayer forJoinSounds() =>
      Platform.isAndroid ? const _PhonePlayer() : const _SystemPlayer();

  /// Plays [samples], one channel at [toneRate], on the speaker that the call
  /// calls [speakerId], or on the system's own choice if that is null or gone. Never throws: a missing sound must not break a call.
  Future<void> play(Int16List samples, {String? speakerId});

  /// Plays one channel of 16-bit samples at [toneRate], in the same way. The system shows
  /// [name] beside its volume.
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  });
}

/// A sound that plays to the person.
abstract interface class SoundPlayback {
  /// Completes when it has ended or was stopped, with whether the system played all of it.
  Future<bool> get done;
  void stop();
}

class _SystemPlayer implements SoundPlayer {
  const _SystemPlayer();

  @override
  Future<void> play(Int16List samples, {String? speakerId}) =>
      start(samples, name: 'Call sounds', speakerId: speakerId).done;

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) => _SystemPlayback(samples, name, speakerId);
}

class _SystemPlayback implements SoundPlayback {
  _SystemPlayback(Int16List samples, String name, String? speakerId) {
    done = _play(samples, name, speakerId, _isStopped.address).whenComplete(() {
      _isOver = true;
      calloc.free(_isStopped);
    });
  }

  /// The other thread looks here. Isolates share no other memory.
  final Pointer<Int32> _isStopped = calloc<Int32>();
  bool _isOver = false;

  @override
  late final Future<bool> done;

  @override
  void stop() {
    if (!_isOver) _isStopped.value = 1;
  }

  static Future<bool> _play(
    Int16List samples,
    String name,
    String? speakerId,
    int stopped,
  ) async {
    try {
      // The system's functions wait until the sound has ended.
      return await Isolate.run(() {
        final flag = Pointer<Int32>.fromAddress(stopped);
        bool isStopped() => flag.value != 0;
        return Platform.isWindows
            ? playOnWindows(samples, toneRate, speakerId, isStopped)
            : playOnPulseAudio(samples, toneRate, speakerId, name, isStopped);
      });
    } on Object {
      // There is no speaker, or no sound system.
      return false;
    }
  }
}

/// A phone plays one sound at a time, wherever the call is heard.
class _PhonePlayer implements SoundPlayer {
  const _PhonePlayer();

  @override
  Future<void> play(Int16List samples, {String? speakerId}) =>
      start(samples, name: '').done;

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) => _PhonePlayback(samples);
}

class _PhonePlayback implements SoundPlayback {
  _PhonePlayback(Int16List samples) {
    done = playOnPhone(samples).whenComplete(() => _isOver = true);
  }

  bool _isOver = false;

  @override
  late final Future<bool> done;

  @override
  void stop() {
    if (!_isOver) unawaited(stopOnPhone());
  }
}
