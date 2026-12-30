import 'dart:async';
import 'dart:typed_data';

import 'call_service.dart';
import 'gated_tracks.dart';
import 'microphone_access.dart';
import 'noise_removal.dart';
import 'system_microphone.dart';

/// Records the microphone for a voice message. Nothing it does leaves this device, and it
/// writes nothing to the disk.
abstract interface class MessageRecorder {
  /// Hands over what the microphone picks up, after the same clean-up as in a call: one
  /// channel of little-endian 16-bit samples, 48000 a second.
  ///
  /// Throws a [CallException] if it can't. [onEnded] is called once it has stopped, whoever
  /// stopped it, unless it never started.
  Future<void> start({
    required void Function(Uint8List sound) onSound,
    required void Function() onEnded,
    AudioDevice? microphone,
    NoiseSuppression noise = NoiseSuppression.strong,
  });

  /// Nothing is recorded any more when this returns, and the microphone is closed when the
  /// future completes.
  Future<void> stop();
}

class MicrophoneRecorder implements MessageRecorder {
  MicrophoneRecorder(
    this._calls, {
    MicrophoneAccess? access,
    SystemMicrophone? systemMicrophone,
    NoiseRemoval? noise,
    this._open = GatedMicrophone.openForMessage,
  }) : _access = access ?? MicrophoneAccess.ofThisSystem(_calls.microphones),
       _system = systemMicrophone ?? SystemMicrophone.ofThisSystem(),
       _noise = noise ?? NoiseRemoval(VoiceCleaner());

  final CallService _calls;
  final MicrophoneAccess _access;
  final SystemMicrophone _system;
  final NoiseRemoval _noise;
  final Future<GatedMicrophone> Function(
    bool Function() isAllowed, {
    required bool builtInNoiseRemoval,
    String? deviceId,
  })
  _open;

  _Recording? _now;

  /// Opening and closing take turns, because the app has one noise remover.
  Future<void> _turn = Future.value();

  /// A call uses the same noise remover, and starts it for itself.
  bool get _isNeeded =>
      _calls.state.value.phase != CallPhase.idle ||
      _calls.viewerVoice.state.value.isOn;

  @override
  Future<void> start({
    required void Function(Uint8List sound) onSound,
    required void Function() onEnded,
    AudioDevice? microphone,
    NoiseSuppression noise = NoiseSuppression.strong,
  }) async {
    unawaited(stop());
    final recording = _now = _Recording(onEnded);
    final opening = _turn.then((_) async {
      if (recording.isOver) return;
      if (await _access.ask() case final problem?) {
        throw CallException(problem.message);
      }
      final device = microphone ?? await _system.toOpen();
      if (recording.isOver || _isNeeded) return;
      _noise
        ..choice = noise
        ..start();
      final opened = await _open(
        () => !recording.isOver,
        builtInNoiseRemoval: _noise.isBuiltIn,
        deviceId: device?.id,
      );
      recording.microphone = opened;
      if (recording.isOver) return;
      recording.stopListening = opened.listen((sound) {
        if (!recording.isOver) onSound(sound);
      });
      await opened.enable();
      recording.hasStarted = true;
    });
    _turn = opening.onError((_, _) {});
    try {
      await opening;
    } on Object catch (error) {
      if (recording.isOver) return;
      _now = null;
      recording.isOver = true;
      await _close(recording);
      if (error is CallException) rethrow;
      throw const CallException('Could not open the microphone.');
    }
    // A call can have come first.
    if (!recording.hasStarted && identical(_now, recording)) await stop();
  }

  @override
  Future<void> stop() {
    final recording = _now;
    if (recording == null) return _turn;
    _now = null;
    recording.isOver = true;
    recording.microphone?.mediaStreamTrack.enabled = false;
    recording.onEnded();
    return _close(recording);
  }

  Future<void> _close(_Recording recording) => _turn = _turn.then((_) async {
    try {
      await recording.stopListening?.call();
      await recording.microphone?.stop();
      await recording.microphone?.dispose();
    } on Object {
      // It has gone already.
    }
    if (!_isNeeded) _noise.stop();
  });
}

class _Recording {
  _Recording(this.onEnded);

  final void Function() onEnded;
  GatedMicrophone? microphone;
  Future<void> Function()? stopListening;
  bool hasStarted = false;
  bool isOver = false;
}
