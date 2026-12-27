import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/microphone_test.dart';

/// Checks what native/fix_flutter_webrtc.cmake fixes. Needs a microphone, but no server.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Without the fix, this crashes only rarely. So a pass does not prove much.
  testWidgets('received tracks come and go while the app closes them', (
    _,
  ) async {
    const count = 20;
    final from = await rtc.createPeerConnection({});
    final to = await rtc.createPeerConnection({});
    addTearDown(from.dispose);
    addTearDown(to.dispose);
    final tracks = [
      for (var i = 0; i < count; i++)
        await from.addTransceiver(
          kind: rtc.RTCRtpMediaType.RTCRtpMediaTypeAudio,
        ),
    ];

    var isDone = false;
    Future<void> closeAll() async {
      while (!isDone) {
        await Future.wait([
          for (var i = 1; i <= count; i++)
            rtc.WebRTC.invokeMethod('mediaStreamTrackSetEnable', {
              'trackId': 'test-$i',
              'enabled': false,
            }),
        ]);
      }
    }

    final closing = closeAll();
    for (var i = 0; i < 30; i++) {
      for (final track in tracks) {
        await track.setDirection(
          i.isEven
              ? rtc.TransceiverDirection.SendOnly
              : rtc.TransceiverDirection.Inactive,
        );
      }
      final offer = await from.createOffer();
      await from.setLocalDescription(offer);
      // As in a call, so a track that comes back has the name it had before.
      offer.sdp = withOwnNames(offer.sdp!, 'test');
      await to.setRemoteDescription(offer);
      final answer = await to.createAnswer();
      await to.setLocalDescription(answer);
      await from.setRemoteDescription(answer);
    }
    isDone = true;
    await closing;
  });

  // Without the fix, this usually crashes.
  testWidgets('a stream gains and loses pictures while the app shows it', (
    _,
  ) async {
    const count = 20;
    final from = await rtc.createPeerConnection({});
    final to = await rtc.createPeerConnection({});
    final renderer = rtc.RTCVideoRenderer();
    await renderer.initialize();
    addTearDown(from.dispose);
    addTearDown(to.dispose);
    addTearDown(renderer.dispose);
    final tracks = [
      for (var i = 0; i < count; i++)
        await from.addTransceiver(
          kind: rtc.RTCRtpMediaType.RTCRtpMediaTypeVideo,
        ),
    ];
    rtc.MediaStream? shared;
    to.onTrack = (event) => shared = event.streams.single;

    var isDone = false;
    Future<void> showAll() async {
      while (!isDone) {
        await Future.wait([
          for (var i = 0; i < 50; i++) renderer.setSrcObject(stream: shared),
        ]);
      }
    }

    final showing = showAll();
    for (var i = 0; i < 40; i++) {
      // The first one stays, so it is the same stream all the time.
      for (final track in tracks.skip(1)) {
        await track.setDirection(
          i.isEven
              ? rtc.TransceiverDirection.SendOnly
              : rtc.TransceiverDirection.Inactive,
        );
      }
      final offer = await from.createOffer();
      await from.setLocalDescription(offer);
      offer.sdp = offer.sdp!.replaceAll('a=msid:- ', 'a=msid:shared ');
      await to.setRemoteDescription(offer);
      final answer = await to.createAnswer();
      await to.setLocalDescription(answer);
      await from.setRemoteDescription(answer);
    }
    isDone = true;
    await showing;
    expect(shared!.id, 'shared');
  });

  // Without the fix, this freezes the app.
  testWidgets('microphones close while another one records', (_) async {
    for (var i = 0; i < 5; i++) {
      final test = LoopbackMicrophoneTest();
      addTearDown(test.stop);
      await test.start();
    }
    for (var i = 0; i < 25; i++) {
      final streams = await Future.wait([
        for (var i = 0; i < 50; i++)
          rtc.navigator.mediaDevices.getUserMedia({'audio': true}),
      ]);
      await Future.wait([for (final stream in streams) stream.dispose()]);
    }
  });
}
