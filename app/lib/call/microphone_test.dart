import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart'
    show AudioCaptureOptions, LocalAudioTrack;

import 'call_service.dart';
import 'microphone_access.dart';
import 'microphone_use.dart';
import 'noise_removal.dart';
import 'own_loop.dart';
import 'system_microphone.dart';

/// Plays a person's own voice back to them, so that they can check their
/// microphone and speaker without a call.
///
/// Nothing is recorded, and nothing leaves this device.
abstract interface class MicrophoneTest {
  /// Starts playing the microphone back. Null devices are the ones in use now.
  /// Throws a [CallException] if it can't. Stopping in the meantime cancels it.
  Future<void> start({
    AudioDevice? microphone,
    AudioDevice? speaker,
    NoiseSuppression noise = NoiseSuppression.strong,
  });

  /// Stops at once and lets go of the microphone.
  Future<void> stop();

  /// How loud the microphone is, from 0 to 1, or 0 when the test is not running.
  Future<double> level();
}

/// Sends the microphone through a connection from this app to itself, so the
/// person hears what a call would do to their voice.
class LoopbackMicrophoneTest implements MicrophoneTest {
  LoopbackMicrophoneTest({
    SystemMicrophone? systemMicrophone,
    MicrophoneUse? use,
    this._access,
  }) : _system = systemMicrophone ?? SystemMicrophone.ofThisSystem(),
       _use = use ?? MicrophoneUse.shared;

  final SystemMicrophone _system;
  final MicrophoneUse _use;

  /// Asked first. Null where opening the microphone is the question.
  final MicrophoneAccess? _access;
  late final _noise = NoiseRemoval(VoiceCleaner(), use: _use);
  _Loop? _loop;

  @override
  Future<void> start({
    AudioDevice? microphone,
    AudioDevice? speaker,
    NoiseSuppression noise = NoiseSuppression.strong,
  }) async {
    // Take the old one's place before any wait, so that stop() always finds this one.
    final old = _loop;
    final loop = _loop = _Loop(_use);
    // Its microphone can still open after the loop was closed.
    final opening = Object();
    _use.add(opening);
    try {
      await old?.close();
      if (!identical(_loop, loop)) return;
      if (await _access?.ask() case final problem?) {
        throw CallException(problem.message);
      }
      if (!identical(_loop, loop)) return;
      _noise
        ..choice = noise
        ..start();
      final opened = microphone ?? await _system.toOpen();
      if (!identical(_loop, loop)) return;
      await loop.open(opened, speaker, _noise.isBuiltIn);
    } on Object catch (error) {
      await loop.close();
      // Stopping tears down the connection on purpose, which is not a failure.
      if (!identical(_loop, loop)) return;
      _loop = null;
      _noise.stop();
      if (error is CallException) rethrow;
      throw const CallException('Could not test the microphone.');
    } finally {
      _use.remove(opening);
    }
  }

  @override
  Future<void> stop() async {
    final loop = _loop;
    _loop = null;
    await loop?.close();
    if (_loop == null) _noise.stop();
  }

  @override
  Future<double> level() async => await _loop?.level() ?? 0;
}

class _Loop {
  /// Its microphone is open from the start.
  _Loop(this._use) {
    _use.add(this);
  }

  final MicrophoneUse _use;
  LocalAudioTrack? _microphone;
  final _connection = OwnLoop();
  var _isClosed = false;

  Future<void> open(
    AudioDevice? microphone,
    AudioDevice? speaker,
    bool builtInNoiseRemoval,
  ) async {
    _check();
    if (microphone != null) await rtc.Helper.selectAudioInput(microphone.id);
    if (speaker != null) await rtc.Helper.selectAudioOutput(speaker.id);
    // The same clean-up of the sound as in a call.
    final track = _microphone = await LocalAudioTrack.create(
      AudioCaptureOptions(
        noiseSuppression: builtInNoiseRemoval,
        // Without it, this opens the system's first one, whatever was selected.
        deviceId: microphone?.id,
      ),
    );
    _check();

    await _connection.open(
      track.mediaStreamTrack,
      track.mediaStream,
      isHeard: true,
    );
  }

  void _check() {
    if (_isClosed) throw StateError('stopped');
  }

  Future<double> level() async {
    for (final report in await _connection.stats()) {
      if (report.type != 'media-source') continue;
      return (report.values['audioLevel'] as num?)?.toDouble() ?? 0;
    }
    return 0;
  }

  Future<void> close() async {
    _isClosed = true;
    final microphone = _microphone;
    _microphone = null;
    try {
      await microphone?.stop();
      await microphone?.dispose();
      await _connection.close();
    } finally {
      _use.remove(this);
    }
  }
}
