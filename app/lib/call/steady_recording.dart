import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// Keeps WebRTC recording while the microphone of a call is closed.
///
/// WebRTC stops recording once every microphone track in the app is closed. Then nothing
/// measures how loud someone is, so their voice can't open the microphone again, and the
/// first half second after they press their talk key gets lost.
///
/// So this has a second track, which stays open in a connection that leads nowhere. It never
/// learns of another end or gets a way out, so WebRTC neither encodes nor sends anything
/// of it.
class SteadyRecording {
  SteadyRecording._(this._stream, this._connection);

  final rtc.MediaStream _stream;
  final rtc.RTCPeerConnection _connection;

  @visibleForTesting
  rtc.RTCPeerConnection get connection => _connection;

  /// [stream] has to be one of its own, because closing a track closes it everywhere.
  static Future<SteadyRecording> start(rtc.MediaStream stream) async {
    final connection = await rtc.createPeerConnection(const {
      'iceServers': <Object>[],
      // Without a relay to use, it has no address at all.
      'iceTransportPolicy': 'relay',
    });
    final recording = SteadyRecording._(stream, connection);
    try {
      await connection.addTrack(stream.getAudioTracks().single, stream);
      // WebRTC counts the track from here on.
      await connection.setLocalDescription(await connection.createOffer());
    } catch (_) {
      await recording.stop();
      rethrow;
    }
    return recording;
  }

  Future<void> stop() async {
    await _connection.dispose();
    for (final track in _stream.getTracks()) {
      await track.stop();
    }
    await _stream.dispose();
  }
}
