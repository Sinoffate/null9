// Shows a picture of the screen on Windows, and looks at whether its colors and its place are
// right. Build it with NULL9_TEST_SHOW_ON_PROCESSOR=1 where there is no graphics card.
// native/hw_show/README.md says more.
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';

// Both pictures are made this small, so that it doesn't matter how sharp their edges are.
const _width = 64;
const _height = 48;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('video has the same colors as before', (tester) async {
    final renderer = RTCVideoRenderer();
    await renderer.initialize();
    final shown = GlobalKey();
    Widget screen() => Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Nothing is the same when it is turned over.
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: ColoredBox(color: Color(0xFFD02020))),
                Expanded(child: ColoredBox(color: Color(0xFF20B040))),
                Expanded(child: ColoredBox(color: Color(0xFF2040D0))),
                Expanded(child: ColoredBox(color: Color(0xFFF0E060))),
              ],
            ),
          ),
          Expanded(
            child: RepaintBoundary(
              key: shown,
              child: RTCVideoView(
                renderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              ),
            ),
          ),
        ],
      ),
    );
    await tester.pumpWidget(screen());
    await const MethodChannel('null9/window').invokeMethod<void>('raise');

    final screens = await desktopCapturer.getSources(
      types: [SourceType.Screen],
    );
    final stream = await navigator.mediaDevices.getDisplayMedia({
      'video': {
        'deviceId': {'exact': screens.first.id},
        'mandatory': {'frameRate': 15.0},
      },
    });
    renderer.srcObject = stream;
    // It only looks for video when it is built.
    await tester.pumpWidget(screen());
    final track = stream.getVideoTracks().first;

    final onCard = DynamicLibrary.open(
      'flutter_webrtc_plugin.dll',
    ).lookupFunction<Int32 Function(), int Function()>('null9_shows_on_card')();
    expect(onCard, 1, reason: 'the old way showed it');

    // The picture shows itself, smaller and smaller, and needs some time for that.
    late Uint8List wanted, got;
    var difference = double.infinity;
    for (var i = 0; i < 20 && difference > 4; i++) {
      for (var j = 0; j < 10; j++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // This makes RGB on the processor, as the app did for what it showed.
      final picture = (await track.captureFrame()).asUint8List();
      final codec = await ui.instantiateImageCodec(picture);
      final before = (await codec.getNextFrame()).image;
      wanted = await _small(
        before,
        Offset.zero & Size(before.width.toDouble(), before.height.toDouble()),
      );
      final boundary =
          shown.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final now = await boundary.toImage();
      got = await _small(
        now,
        Alignment.center.inscribe(
          applyBoxFit(
            BoxFit.contain,
            Size(before.width.toDouble(), before.height.toDouble()),
            boundary.size,
          ).destination,
          Offset.zero & boundary.size,
        ),
      );
      difference = _difference(wanted, got);
    }
    printOnFailure('before: ${await _png(wanted)}');
    printOnFailure('now: ${await _png(got)}');
    expect(difference, lessThanOrEqualTo(4));
    // Two empty pictures would be alike, too.
    expect(_difference(wanted, _turnedOver(wanted)), greaterThan(20));

    renderer.srcObject = null;
    await tester.pumpWidget(const SizedBox());
    await renderer.dispose();
    await track.stop();
    await stream.dispose();
    await tester.pump(const Duration(seconds: 1));
  }, skip: !Platform.isWindows);
}

Future<Uint8List> _small(ui.Image image, Rect part) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    part,
    Offset.zero & Size(_width.toDouble(), _height.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final small = await recorder.endRecording().toImage(_width, _height);
  return (await small.toByteData())!.buffer.asUint8List();
}

/// How far apart red, green and blue are, from 0 to 255, on average.
double _difference(Uint8List one, Uint8List other) {
  var sum = 0;
  for (var i = 0; i < one.length; i++) {
    if (i % 4 != 3) sum += (one[i] - other[i]).abs();
  }
  return sum / (_width * _height * 3);
}

Uint8List _turnedOver(Uint8List pixels) => Uint8List.fromList([
  for (var row = _height - 1; row >= 0; row--)
    ...pixels.sublist(row * _width * 4, (row + 1) * _width * 4),
]);

/// Threads can read a log, but not download a file.
Future<String> _png(Uint8List pixels) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: _width,
    height: _height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final codec = await descriptor.instantiateCodec();
  final image = (await codec.getNextFrame()).image;
  final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  return base64Encode(png.buffer.asUint8List());
}
