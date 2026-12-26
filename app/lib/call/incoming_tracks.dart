// The kit switches incoming tracks on by itself. Stopping that needs parts that
// it keeps for itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_webrtc/src/native/media_stream_track_impl.dart';
import 'package:flutter_webrtc/src/native/rtc_peerconnection_impl.dart';

/// Sound or a picture from someone else. Only [isOpen] can switch it on.
class IncomingTrack extends MediaStreamTrackNative {
  IncomingTrack._(rtc.MediaStreamTrack track, String connection)
    : super(track.id!, track.label!, track.kind!, false, connection);

  bool get isOpen => enabled;
  set isOpen(bool isOpen) => super.enabled = isOpen;

  /// The kit uses this to switch every new track on, so it only closes.
  @override
  set enabled(bool isEnabled) {
    if (!isEnabled) super.enabled = false;
  }
}

/// Makes a connection in which every new track is an [IncomingTrack] that starts
/// closed. Apart from that, it does what the kit's own function does.
Future<rtc.RTCPeerConnection> connectWithSilentTracks(
  Map<String, dynamic> configuration, [
  Map<String, dynamic> constraints = const {},
]) async {
  final made = await rtc.WebRTC.invokeMethod('createPeerConnection', {
    'configuration': configuration,
    'constraints': constraints.isEmpty
        ? {
            'mandatory': <String, dynamic>{},
            'optional': [
              {'DtlsSrtpKeyAgreement': true},
            ],
          }
        : constraints,
  });
  return _Connection(made['peerConnectionId'] as String, configuration);
}

/// Closes each new track before the media library can play anything from it.
class _Connection extends RTCPeerConnectionNative {
  _Connection(this._id, Map<String, dynamic> configuration)
    // The kit's parameter is private there, so it can't be a super parameter.
    // ignore: use_super_parameters
    : super(_id, configuration);

  final String _id;
  final _tracks = <String, IncomingTrack>{};

  /// Runs for each offer from the server. Sound in it starts only once we
  /// answer, so close what is new before that.
  @override
  Future<void> setRemoteDescription(
    rtc.RTCSessionDescription description,
  ) async {
    await super.setRemoteDescription(description);
    for (final transceiver in await getTransceivers()) {
      final track = transceiver.receiver.track;
      if (_tracks[track?.id]?.isOpen ?? false) continue;
      track?.enabled = false;
    }
  }

  @override
  set onTrack(void Function(rtc.RTCTrackEvent event)? listener) {
    super.onTrack = listener == null
        ? null
        : (event) {
            final track = IncomingTrack._(event.track, _id)..isOpen = false;
            _tracks[track.id] = track;
            listener(
              rtc.RTCTrackEvent(
                receiver: event.receiver,
                streams: event.streams,
                track: track,
                transceiver: event.transceiver,
              ),
            );
          };
  }
}
