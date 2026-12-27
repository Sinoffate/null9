import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/steady_recording.dart';

class _FakeTrack extends Fake implements rtc.MediaStreamTrack {
  @override
  bool enabled = true;
  bool isStopped = false;
  bool wasOpenWhenStopped = false;

  @override
  Future<void> stop() async {
    wasOpenWhenStopped = enabled;
    isStopped = true;
  }
}

class _FakeStream extends Fake implements rtc.MediaStream {
  final track = _FakeTrack();
  bool isDisposed = false;

  @override
  List<rtc.MediaStreamTrack> getTracks() => [track];
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => [track];
  @override
  Future<void> dispose() async => isDisposed = true;
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const library = MethodChannel('FlutterWebRTC.Method');
  tearDown(() => messenger.setMockMethodCallHandler(library, null));

  test('lets go of the microphone when it can not start', () async {
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method == 'createPeerConnection') {
        throw PlatformException(code: 'failed');
      }
      return null;
    });
    final stream = _FakeStream();
    await expectLater(SteadyRecording.start(stream), throwsA(anything));
    expect(stream.track.isStopped, isTrue);
    // WebRTC would go on recording if it was still open.
    expect(stream.track.wasOpenWhenStopped, isFalse);
    expect(stream.isDisposed, isTrue);
  });

  test('a call asks for every address, whatever was set before', () async {
    Object? asked;
    messenger.setMockMethodCallHandler(library, (call) async {
      if (call.method != 'createPeerConnection') return null;
      asked = (call.arguments as Map)['configuration'];
      return {'peerConnectionId': 'one'};
    });
    await CallConnections(
      decrypt: (_) async {},
      encrypt: (_, _) async {},
    ).connect({'sdpSemantics': 'unified-plan'});
    expect(asked, {
      'sdpSemantics': 'unified-plan',
      'iceTransportPolicy': 'all',
    });
  });
}
