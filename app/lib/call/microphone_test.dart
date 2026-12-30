import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart'
    show AudioCaptureOptions, LocalAudioTrack;

import 'call_service.dart';
import 'microphone_use.dart';
import 'noise_removal.dart';
import 'steady_recording.dart';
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
  }) : _system = systemMicrophone ?? SystemMicrophone.ofThisSystem(),
       _use = use ?? MicrophoneUse.shared;

  final SystemMicrophone _system;
  final MicrophoneUse _use;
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
      _noise
        ..choice = noise
        ..start();
      final opened = microphone ?? await _system.toOpen();
      if (!identical(_loop, loop)) return;
      await loop.open(opened, speaker, _noise.isBuiltIn);
    } on Object {
      await loop.close();
      // Stopping tears down the connection on purpose, which is not a failure.
      if (!identical(_loop, loop)) return;
      _loop = null;
      _noise.stop();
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
  rtc.RTCPeerConnection? _from;
  rtc.RTCPeerConnection? _to;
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

    // Without servers to ask, both ends only know this device's own addresses.
    const nobodyElse = {'iceServers': <Object>[], ...anyAddress};
    final from = _from = await rtc.createPeerConnection(nobodyElse);
    _check();
    final to = _to = await rtc.createPeerConnection(nobodyElse);
    _check();
    // An end can only take addresses once it knows the other one.
    final forFrom = <rtc.RTCIceCandidate>[];
    final forTo = <rtc.RTCIceCandidate>[];
    var isConnected = false;
    void pass(
      rtc.RTCPeerConnection end,
      List<rtc.RTCIceCandidate> waiting,
      rtc.RTCIceCandidate candidate,
    ) {
      if (_isClosed) return;
      if (isConnected) {
        // It fails when the test stops at that moment, and then it doesn't matter.
        end.addCandidate(candidate).ignore();
      } else {
        waiting.add(candidate);
      }
    }

    from.onIceCandidate = (candidate) => pass(to, forTo, candidate);
    to.onIceCandidate = (candidate) => pass(from, forFrom, candidate);

    await from.addTrack(track.mediaStreamTrack, track.mediaStream);
    final offer = await from.createOffer();
    await from.setLocalDescription(offer);
    await to.setRemoteDescription(offer);
    final answer = await to.createAnswer();
    await to.setLocalDescription(answer);
    await from.setRemoteDescription(answer);
    _check();
    isConnected = true;
    for (final candidate in forTo) {
      await to.addCandidate(candidate);
    }
    for (final candidate in forFrom) {
      await from.addCandidate(candidate);
    }
    _check();
  }

  void _check() {
    if (_isClosed) throw StateError('stopped');
  }

  Future<double> level() async {
    for (final report in await _from?.getStats() ?? const <rtc.StatsReport>[]) {
      if (report.type != 'media-source') continue;
      return (report.values['audioLevel'] as num?)?.toDouble() ?? 0;
    }
    return 0;
  }

  Future<void> close() async {
    _isClosed = true;
    final (microphone, from, to) = (_microphone, _from, _to);
    _microphone = null;
    _from = null;
    _to = null;
    try {
      await microphone?.stop();
      await microphone?.dispose();
      await from?.dispose();
      await to?.dispose();
    } finally {
      _use.remove(this);
    }
  }
}
