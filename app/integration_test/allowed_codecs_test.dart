import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/share_support.dart';

/// Checks that the media library agrees with `allowed_codecs.dart`. Needs no server.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const sent = {'opus', 'vp8', 'h264', 'rtx'};
  final received = {
    ...sent,
    for (final format in ShareFormat.playedHere) format.name,
  };

  Set<String> codecsIn(String? sdp) => {
    for (final name in RegExp(
      r'^a=rtpmap:\d+ ([^/]+)',
      multiLine: true,
    ).allMatches(sdp!))
      name[1]!.toLowerCase(),
  };

  Future<rtc.RTCPeerConnection> open({bool watches = false}) async {
    final connections = CallConnections(
      decrypt: (_) async {},
      encrypt: (_, _) async {},
    );
    if (watches) {
      connections
        ..isWatched = ((_) => true)
        ..setNewer = (_, _) async {};
    }
    final connection = await connections.connect({});
    addTearDown(connection.dispose);
    return connection;
  }

  Future<void> addBoth(rtc.RTCPeerConnection connection) async {
    for (final kind in [
      rtc.RTCRtpMediaType.RTCRtpMediaTypeAudio,
      rtc.RTCRtpMediaType.RTCRtpMediaTypeVideo,
    ]) {
      await connection.addTransceiver(
        kind: kind,
        init: rtc.RTCRtpTransceiverInit(
          direction: rtc.TransceiverDirection.SendOnly,
        ),
      );
    }
  }

  testWidgets('a call offers and accepts only what it encrypts', (_) async {
    final other = await rtc.createPeerConnection({});
    addTearDown(other.dispose);
    await addBoth(other);
    final everything = await other.createOffer();
    expect(codecsIn(everything.sdp), containsAll(['opus', 'vp8', 'vp9']));
    await other.setLocalDescription(everything);

    final ours = await open();
    await ours.setRemoteDescription(everything);
    final answer = await ours.createAnswer();
    expect(codecsIn(answer.sdp), containsAll(['opus', 'vp8', 'rtx']));
    expect(sent, containsAll(codecsIn(answer.sdp)));
    await ours.setLocalDescription(answer);
    await other.setRemoteDescription(answer);

    final sender = await open();
    await addBoth(sender);
    final offer = await sender.createOffer();
    expect(codecsIn(offer.sdp), containsAll(['opus', 'vp8', 'rtx']));
    expect(sent, containsAll(codecsIn(offer.sdp)));
    await sender.setLocalDescription(offer);
  });

  testWidgets('a share that someone watches may also come in a newer format', (
    _,
  ) async {
    final other = await rtc.createPeerConnection({});
    addTearDown(other.dispose);
    await addBoth(other);
    final ours = await open(watches: true);
    await ours.setRemoteDescription(await other.createOffer());
    final answer = await ours.createAnswer();
    expect(codecsIn(answer.sdp), received);
  });

  testWidgets('a picture in another codec is declined, and the rest goes on', (
    _,
  ) async {
    final other = await rtc.createPeerConnection({});
    addTearDown(other.dispose);
    await addBoth(other);
    final offer = await other.createOffer();
    await other.setLocalDescription(offer);
    // As if the server offered a picture in VP9 only.
    final onlyVp9 = offer.sdp!.replaceAll(RegExp('(VP8|H264|AV1|H265)/'), 'X/');

    final ours = await open();
    await ours.setRemoteDescription(
      rtc.RTCSessionDescription(onlyVp9, 'offer'),
    );
    final answer = await ours.createAnswer();
    expect(answer.sdp, contains(RegExp('^m=audio 9 ', multiLine: true)));
    expect(answer.sdp, contains(RegExp('^m=video 0 ', multiLine: true)));
    expect(codecsIn(answer.sdp), isNot(contains('vp9')));
    await ours.setLocalDescription(answer);
  });
}
