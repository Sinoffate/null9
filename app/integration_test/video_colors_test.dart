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
import 'package:null9/debug_log/card_pictures.dart';
import 'package:null9/debug_log/debug_log.dart';
import 'package:null9/debug_log/log_entry.dart';

// Both pictures are made this small, which also makes them short enough for the log.
const _width = 64;
const _height = 48;

const _bars = [
  Color(0xFFD02020),
  Color(0xFF20B040),
  Color(0xFF2040D0),
  Color(0xFFF0E060),
];

/// A row in the middle of each bar. The window covers most of the screen, from its top left.
const _rows = [8, 18, 29, 40];
const _column = 10;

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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final color in _bars)
                  Expanded(child: ColoredBox(color: color)),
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
    final refused = <LogEntry>[];
    final looks = CardPictures.here!.follow(DebugLog()..onAdd = refused.add);
    expect(onCard, 1, reason: 'the old way showed it');

    // The picture shows itself, smaller and smaller, and needs some time for that.
    late Uint8List wanted, got;
    for (var i = 0; i < 20; i++) {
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
      if (_wrong(wanted, got).isEmpty) break;
    }
    printOnFailure('before: ${await _png(wanted)}');
    printOnFailure('now: ${await _png(got)}');
    expect(_wrong(wanted, got), isEmpty);

    // It looks every 10 seconds.
    for (var i = 0; i < 11; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    looks.cancel();
    expect([for (final entry in refused) entry.values], isEmpty);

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

/// The bars whose color is not what the app drew, or not what the old way makes of it.
List<String> _wrong(Uint8List before, Uint8List now) => [
  for (final (i, row) in _rows.indexed)
    if (!_isNear(_color(now, row), _color(before, row), 2) ||
        !_isNear(_color(now, row), _parts(_bars[i]), 6))
      'bar $i: ${_color(now, row)}, before ${_color(before, row)}',
];

bool _isNear(List<int> one, List<int> other, int limit) =>
    one.indexed.every((part) => (part.$2 - other[part.$1]).abs() <= limit);

List<int> _color(Uint8List pixels, int row) {
  final start = (row * _width + _column) * 4;
  return pixels.sublist(start, start + 3);
}

List<int> _parts(Color color) => [
  for (final part in [color.r, color.g, color.b]) (part * 255).round(),
];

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
