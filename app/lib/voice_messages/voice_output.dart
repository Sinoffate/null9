import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:voice_messages/voice_messages.dart';

import '../sounds/pulse_audio.dart';
import '../sounds/windows_audio.dart';

/// Plays voice messages to the person only. They go to the system, and never near a call.
abstract interface class VoiceOutput {
  factory VoiceOutput.forThisSystem() =>
      Platform.isAndroid ? const _PhoneOutput() : const _DesktopOutput();

  /// Plays [message] from the sample with the number [from], on the speaker that calls know
  /// as [speakerId], or on the system's own choice if that is null or gone. [speed] is how
  /// many times faster than it was said.
  VoicePlayback start(
    VoiceMessage message,
    int from, {
    required double speed,
    String? speakerId,
  });
}

abstract interface class VoicePlayback {
  /// How many samples of the message were heard, about.
  int get heard;

  /// Completes when nothing plays any more, with whether it was heard to its end.
  Future<bool> get done;

  void stop();
}

/// How much of a sound the systems get ahead of time.
const _ahead = voiceRate ~/ 5;

/// How much was heard of a message once the system has got [given] samples of it.
int _heardOf(int given, double speed) =>
    max(0, given - (_ahead * speed).round());

class _DesktopOutput implements VoiceOutput {
  const _DesktopOutput();

  @override
  VoicePlayback start(
    VoiceMessage message,
    int from, {
    required double speed,
    String? speakerId,
  }) => _DesktopPlayback(
    message.startReading(from, speed: speed),
    speed,
    speakerId,
  );
}

/// What both threads look at. Isolates share no other memory.
final class _Shared extends Struct {
  @Int32()
  external int isStopped;

  /// How many samples of the message the system has got.
  @Int64()
  external int given;
}

class _DesktopPlayback implements VoicePlayback {
  _DesktopPlayback(int reader, this._speed, String? speakerId) {
    done = _play(reader, speakerId, _shared.address).whenComplete(() {
      _given = _shared.ref.given;
      _isOver = true;
      calloc.free(_shared);
    });
  }

  final double _speed;
  final Pointer<_Shared> _shared = calloc<_Shared>();
  int _given = 0;
  bool _isOver = false;

  @override
  late final Future<bool> done;

  @override
  int get heard => _heardOf(_isOver ? _given : _shared.ref.given, _speed);

  @override
  void stop() {
    if (!_isOver) _shared.ref.isStopped = 1;
  }

  static Future<bool> _play(int reader, String? speakerId, int shared) async {
    try {
      // The system's functions wait until the sound has ended.
      return await Isolate.run(() => _run(reader, speakerId, shared));
    } on Object {
      // There is no speaker or no sound system, or the message is damaged.
      return false;
    }
  }

  static bool _run(int address, String? speakerId, int shared) {
    final reader = VoiceReader(address);
    final state = Pointer<_Shared>.fromAddress(shared).ref;
    final all = reader.left;
    bool isStopped() => state.isStopped != 0;
    Int16List? next() {
      final piece = reader.next();
      state.given = all - reader.left;
      return piece;
    }

    try {
      return Platform.isWindows
          ? streamToWindows(
              next,
              VoiceReader.pieceLength,
              voiceRate,
              speakerId,
              isStopped,
            )
          : streamToPulseAudio(
              next,
              VoiceReader.pieceLength,
              voiceRate,
              speakerId,
              'Voice message',
              isStopped,
            );
    } finally {
      reader.close();
    }
  }
}

/// A phone plays on whatever it plays music on.
class _PhoneOutput implements VoiceOutput {
  const _PhoneOutput();

  @override
  VoicePlayback start(
    VoiceMessage message,
    int from, {
    required double speed,
    String? speakerId,
  }) => _PhonePlayback(message.startReading(from, speed: speed), speed);
}

class _PhonePlayback implements VoicePlayback {
  _PhonePlayback(int reader, this._speed) {
    done = _play(VoiceReader(reader));
  }

  /// VoiceChannel.kt.
  static const _channel = MethodChannel('null9/voice_messages');

  final double _speed;
  int _given = 0;
  bool _isStopped = false;

  @override
  late final Future<bool> done;

  @override
  int get heard => _heardOf(_given, _speed);

  @override
  void stop() => _isStopped = true;

  Future<bool> _play(VoiceReader reader) async {
    final all = reader.left;
    var isWhole = false;
    try {
      await _channel.invokeMethod<void>('open', voiceRate);
      try {
        while (!_isStopped) {
          final piece = reader.next();
          if (piece == null) {
            isWhole = true;
            break;
          }
          _given = all - reader.left;
          final bytes = piece.buffer.asUint8List(
            piece.offsetInBytes,
            piece.lengthInBytes,
          );
          // Answers once the phone has room for more.
          await _channel.invokeMethod<void>('write', bytes);
        }
      } finally {
        await _channel.invokeMethod<void>('close', isWhole);
      }
      return isWhole;
    } on Exception {
      // There is no sound system, or the message is damaged.
      return false;
    } finally {
      reader.close();
    }
  }
}
