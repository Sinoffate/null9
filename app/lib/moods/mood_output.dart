import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../sounds/pulse_audio.dart';
import '../sounds/tones.dart';
import '../sounds/windows_audio.dart';
import 'moods.dart';
import 'sound_loop.dart';

/// Plays a mood to the person only. It goes to the system, and never near a call.
abstract interface class MoodOutput {
  factory MoodOutput.forThisSystem() =>
      Platform.isAndroid ? const _PhoneOutput() : const _DesktopOutput();

  /// Repeats [mood] until it is stopped, on the speaker that calls know as [speakerId], or
  /// on the system's own choice if that is null or gone.
  MoodPlayback start(Mood mood, {required double volume, String? speakerId});
}

abstract interface class MoodPlayback {
  /// From 0 to 1. It changes within a moment, and without a click.
  double get volume;
  set volume(double volume);

  /// Completes when nothing plays any more. Before [stop], that means that the speaker or
  /// the sound system is gone.
  Future<void> get done;

  /// Fades out.
  void stop();
}

/// How long going from silence to full volume takes, in samples.
const _fade = toneRate * 8 ~/ 10;

class _DesktopOutput implements MoodOutput {
  const _DesktopOutput();

  @override
  MoodPlayback start(Mood mood, {required double volume, String? speakerId}) =>
      _DesktopPlayback(mood, volume, speakerId);
}

/// What both threads look at. Isolates share no other memory.
final class _Shared extends Struct {
  @Int32()
  external int isStopped;
  @Float()
  external double volume;
}

class _DesktopPlayback implements MoodPlayback {
  _DesktopPlayback(Mood mood, this._volume, String? speakerId) {
    _shared.ref.volume = _volume;
    done = _play(mood, speakerId, _shared.address).whenComplete(() {
      _isOver = true;
      calloc.free(_shared);
    });
  }

  final Pointer<_Shared> _shared = calloc<_Shared>();
  bool _isOver = false;
  double _volume;

  @override
  late final Future<void> done;

  @override
  double get volume => _volume;
  @override
  set volume(double volume) {
    _volume = volume;
    if (!_isOver) _shared.ref.volume = volume;
  }

  @override
  void stop() {
    if (!_isOver) _shared.ref.isStopped = 1;
  }

  static Future<void> _play(Mood mood, String? speakerId, int shared) async {
    try {
      // The system's functions wait while they have enough. The sound is made there too,
      // and its memory is free again when that thread ends.
      await Isolate.run(() => _run(mood, speakerId, shared));
    } on Object {
      // There is no speaker, or no sound system.
    }
  }

  static void _run(Mood mood, String? speakerId, int shared) {
    final state = Pointer<_Shared>.fromAddress(shared);
    const pieceLength = toneRate ~/ 20;
    final loop = SoundLoop(
      mood.make(),
      pieceLength: pieceLength,
      volume: () => state.ref.isStopped != 0 ? null : state.ref.volume,
      fade: _fade,
    );
    // It ends by itself once it has faded out.
    bool isStopped() => false;
    if (Platform.isWindows) {
      streamToWindows(loop.next, pieceLength, toneRate, speakerId, isStopped);
    } else {
      streamToPulseAudio(
        loop.next,
        pieceLength,
        toneRate,
        speakerId,
        'Channel mood',
        isStopped,
      );
    }
  }
}

/// A phone plays it wherever the call is heard. MoodChannel.kt repeats it there, so that
/// the app has nothing to do meanwhile.
class _PhoneOutput implements MoodOutput {
  const _PhoneOutput();

  @override
  MoodPlayback start(Mood mood, {required double volume, String? speakerId}) =>
      _PhonePlayback(mood, volume);
}

class _PhonePlayback implements MoodPlayback {
  _PhonePlayback(Mood mood, this._volume) {
    done = _play(mood);
  }

  static const _channel = MethodChannel('null9/moods');

  double _volume;
  bool _isStopped = false;

  /// Whether the phone has it. There is only one at a time, so nothing may be sent about
  /// this one before or after that.
  bool _isPlaying = false;

  @override
  late final Future<void> done;

  @override
  double get volume => _volume;
  @override
  set volume(double volume) {
    _volume = volume;
    if (_isPlaying) unawaited(_tell('volume', volume));
  }

  @override
  void stop() {
    _isStopped = true;
    if (_isPlaying) unawaited(_tell('stop'));
    _isPlaying = false;
  }

  Future<void> _play(Mood mood) async {
    final sound = await _make(mood);
    if (_isStopped) return;
    _isPlaying = true;
    // Answers when it has ended.
    await _tell('play', {
      'sound': sound.buffer.asUint8List(),
      'volume': _volume,
    });
    _isPlaying = false;
  }

  /// Apart from the class, or the other thread would be sent all of it.
  static Future<Int16List> _make(Mood mood) => Isolate.run(mood.make);

  static Future<void> _tell(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // A missing sound must not break a call.
    } on MissingPluginException {
      // The same.
    }
  }
}
