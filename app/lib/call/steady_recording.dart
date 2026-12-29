import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// Lets a connection use every address. On Windows and Linux the media library starts each
/// connection with the settings of the last one, so after a [SteadyRecording] every other
/// connection has to ask for this, or it never gets through.
const anyAddress = {'iceTransportPolicy': 'all'};

/// Keeps WebRTC recording while the microphone of a call is closed.
///
/// WebRTC stops recording once every microphone track in the app is closed. Then nothing
/// measures how loud someone is, so their voice can't open the microphone again, and the
/// first half second after they press their talk key gets lost.
///
/// So this has a second track, which stays open in a connection that leads nowhere. It has
/// no address and never learns of another end, so WebRTC neither encodes nor sends anything
/// of it.
class SteadyRecording {
  SteadyRecording._(this._stream, this._connection);

  final rtc.MediaStream _stream;
  final rtc.RTCPeerConnection _connection;

  @visibleForTesting
  rtc.RTCPeerConnection get connection => _connection;

  /// [stream] has to be one of its own, because closing a track closes it everywhere.
  static Future<SteadyRecording> start(rtc.MediaStream stream) async {
    rtc.RTCPeerConnection? connection;
    try {
      connection = await rtc.createPeerConnection(const {
        'iceServers': <Object>[],
        'iceTransportPolicy': 'none',
      });
      await connection.addTrack(stream.getAudioTracks().single, stream);
      // WebRTC counts the track from here on.
      await connection.setLocalDescription(await connection.createOffer());
      return SteadyRecording._(stream, connection);
    } catch (_) {
      await _close(stream, connection);
      rethrow;
    }
  }

  Future<void> stop() => _close(_stream, _connection);

  static Future<void> _close(
    rtc.MediaStream stream,
    rtc.RTCPeerConnection? connection,
  ) async {
    // WebRTC only counts an open track, and would go on recording without any if one goes
    // away while it is open.
    for (final track in stream.getTracks()) {
      track.enabled = false;
    }
    await connection?.dispose();
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
  }
}
