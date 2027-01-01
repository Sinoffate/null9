import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/share_preview.dart';

class _Stream extends Fake implements rtc.MediaStream {
  @override
  String get id => 'stream';
  @override
  String get ownerTag => 'local';
}

class _Track extends Fake implements rtc.MediaStreamTrack {
  @override
  String get id => 'track';
}

void main() {
  testWidgets('shows all of a share from a phone, also after it turns', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const kit = MethodChannel('FlutterWebRTC.Method');
    const sizes = EventChannel('FlutterWebRTC/Texture7');
    late MockStreamHandlerEventSink events;
    messenger
      ..setMockMethodCallHandler(
        kit,
        (call) async =>
            call.method == 'createVideoRenderer' ? {'textureId': 7} : null,
      )
      ..setMockStreamHandler(
        sizes,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
          },
        ),
      );
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(kit, null)
        ..setMockStreamHandler(sizes, null);
    });

    final track = RemoteVideoTrack(
      TrackSource.screenShareVideo,
      _Stream(),
      _Track(),
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(width: 640, height: 360, child: wholePicture(track)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final (width, height, shown) in [
      (1080, 2400, const Size(162, 360)),
      (2400, 1080, const Size(640, 288)),
    ]) {
      events.success({
        'event': 'didTextureChangeVideoSize',
        'width': width,
        'height': height,
      });
      await tester.pumpAndSettle();
      final picture = tester.getRect(find.byType(Texture));
      expect(picture.width, closeTo(shown.width, 0.5));
      expect(picture.height, closeTo(shown.height, 0.5));
      expect(picture.center, const Offset(400, 300));
    }
  });
}
