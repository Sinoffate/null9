// Shares the screen of a Windows computer and looks at what arrives. Build it with
// NULL9_TEST_HDR_PEAK=400, which treats the screen as an HDR one that can get five times
// as bright as white. native/hdr_share/README.md says more.
import 'dart:convert';
import 'dart:io';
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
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

    // WebRTC starts with a small picture, and the window can take a moment to show.
    late List<int> white, gray;
    late Uint8List picture;
    for (var i = 0; i < 15; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      picture = (await received!.captureFrame()).asUint8List();
      final codec = await ui.instantiateImageCodec(picture);
      final image = (await codec.getNextFrame()).image;
      final bytes = (await image.toByteData())!;
      // The window is at the top left of the screen and covers most of it.
      white = _color(image, bytes, 0.2, 0.5);
      gray = _color(image, bytes, 0.8, 0.5);
      if (_isNear(gray, 128, 5) && _isNear(white, isHdr ? 241 : 255, 4)) break;
    }
    await _describe(picture);
    expect(_isNear(gray, 128, 5), isTrue, reason: 'gray is $gray');
    expect(
      _isNear(white, isHdr ? 241 : 255, 4),
      isTrue,
      reason: 'white is $white',
    );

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

bool _isNear(List<int> color, int value, int limit) =>
    color.every((part) => (part - value).abs() <= limit);

/// The color at a place from 0 to 1 in the picture.
List<int> _color(ui.Image image, ByteData bytes, double x, double y) {
  final column = (x * image.width).floor();
  final row = (y * image.height).floor();
  final start = (row * image.width + column) * 4;
  return [for (var i = 0; i < 3; i++) bytes.getUint8(start + i)];
}

/// Puts what helps to understand a failure in the test's output.
Future<void> _describe(Uint8List picture) async {
  final codec = await ui.instantiateImageCodec(picture, targetWidth: 256);
  final small = (await codec.getNextFrame()).image;
  final png = (await small.toByteData(format: ui.ImageByteFormat.png))!;
  final windows = await desktopCapturer.getSources(types: [SourceType.Window]);
  printOnFailure('windows: ${[for (final window in windows) window.name]}');
  printOnFailure('picture: ${base64Encode(png.buffer.asUint8List())}');
}
