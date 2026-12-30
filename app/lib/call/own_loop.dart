import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'steady_recording.dart';

/// A connection from this app to itself, so nothing of it leaves this device.
class OwnLoop {
  rtc.RTCPeerConnection? _from;
  rtc.RTCPeerConnection? _to;
  var _isClosed = false;

  /// Sends [track] of [stream] through it. The other end plays it if [isHeard], and drops it
  /// unopened otherwise. Throws if this was closed meanwhile.
  Future<void> open(
    rtc.MediaStreamTrack track,
    rtc.MediaStream stream, {
    required bool isHeard,
  }) async {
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
        // It fails when this closes at that moment, and then it doesn't matter.
        end.addCandidate(candidate).ignore();
      } else {
        waiting.add(candidate);
      }
    }

    from.onIceCandidate = (candidate) => pass(to, forTo, candidate);
    to.onIceCandidate = (candidate) => pass(from, forFrom, candidate);

    await from.addTrack(track, stream);
    final offer = await from.createOffer(const {
      'mandatory': {'OfferToReceiveVideo': false},
      'optional': <Object>[],
    });
    await from.setLocalDescription(offer);
    await to.setRemoteDescription(offer);
    if (!isHeard) {
      // Turning it down instead would let the first moment through.
      for (final media in await to.getTransceivers()) {
        await media.setDirection(rtc.TransceiverDirection.Inactive);
      }
    }
    final answer = await to.createAnswer();
    await to.setLocalDescription(answer);
    // One end sends only if it believes that the other one takes it.
    answer.sdp = answer.sdp?.replaceAll('a=inactive', 'a=recvonly');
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
    if (_isClosed) throw StateError('closed');
  }

  Future<List<rtc.StatsReport>> stats() async =>
      await _from?.getStats() ?? const [];

  /// Leaves the track open.
  Future<void> close() async {
    _isClosed = true;
    final (from, to) = (_from, _to);
    _from = null;
    _to = null;
    await from?.dispose();
    await to?.dispose();
  }
}
