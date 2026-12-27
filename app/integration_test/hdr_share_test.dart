// Shares the screen of a Windows computer and looks at what arrives. Build it with
// NULL9_TEST_HDR_PEAK=400, which treats the screen as an HDR one that can get five times
// as bright as white. native/hdr_share/README.md says more.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final isHdr = Platform.environment['NULL9_TEST_HDR_PEAK'] == '400';

  testWidgets('a shared screen arrives with the right colors', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            Expanded(child: ColoredBox(color: Color(0xFFFFFFFF))),
            Expanded(child: ColoredBox(color: Color(0xFF808080))),
          ],
        ),
      ),
    );
    // The window first shows when the app has drawn something.
    await const MethodChannel('null9/window').invokeMethod<void>('raise');
    await Future<void>.delayed(const Duration(seconds: 2));

    final screens = await desktopCapturer.getSources(
      types: [SourceType.Screen],
    );
    final stream = await navigator.mediaDevices.getDisplayMedia({
      'video': {
        'deviceId': {'exact': screens.first.id},
        'mandatory': {'frameRate': 15.0},
      },
    });
    final sender = await createPeerConnection({});
    final receiver = await createPeerConnection({});
    sender.onIceCandidate = receiver.addCandidate;
    receiver.onIceCandidate = sender.addCandidate;
    MediaStreamTrack? received;
    receiver.onTrack = (event) => received = event.track;
    await sender.addTrack(stream.getVideoTracks().first, stream);
    final offer = await sender.createOffer();
    await sender.setLocalDescription(offer);
    await receiver.setRemoteDescription(offer);
    final answer = await receiver.createAnswer();
    await receiver.setLocalDescription(answer);
    await sender.setRemoteDescription(answer);

    final deadline = DateTime.now().add(const Duration(seconds: 30));
    var frames = 0;
    while (frames < 30) {
      expect(DateTime.now().isBefore(deadline), isTrue, reason: 'no pictures');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      for (final report in await receiver.getStats()) {
        if (report.type != 'inbound-rtp') continue;
        frames = (report.values['framesDecoded'] as num?)?.toInt() ?? 0;
      }
    }

    final file = await received!.captureFrame();
    if (Platform.environment['NULL9_TEST_PICTURE'] case final path?) {
      await File(path).writeAsBytes(file.asUint8List());
    }
    final codec = await ui.instantiateImageCodec(file.asUint8List());
    final picture = (await codec.getNextFrame()).image;
    final bytes = (await picture.toByteData())!;
    // The window is at the top left of the screen, 1280 wide if that fits.
    final white = _color(picture, bytes, 200, 300);
    final gray = _color(picture, bytes, 900, 300);
    printOnFailure('white $white, gray $gray, size ${picture.width}');
    for (final part in gray) {
      expect(part, closeTo(128, 5));
    }
    for (final part in white) {
      expect(part, isHdr ? closeTo(241, 4) : greaterThan(250));
    }

    // Ending a share must not crash or hang.
    for (final track in stream.getTracks()) {
      await track.stop();
    }
    await stream.dispose();
    await sender.close();
    await receiver.close();
    await Future<void>.delayed(const Duration(seconds: 1));
  }, skip: !Platform.isWindows);
}

List<int> _color(ui.Image picture, ByteData bytes, int x, int y) {
  final start = (y * picture.width + x) * 4;
  return [for (var i = 0; i < 3; i++) bytes.getUint8(start + i)];
}
