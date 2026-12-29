import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/share_preview.dart';

class _FakeScreen extends Fake implements LocalVideoTrack {
  var stops = 0;

  @override
  Future<bool> stop() async {
    stops++;
    return true;
  }
}

void main() {
  testWidgets('draws the pictures of the share part while it is there', (
    tester,
  ) async {
    final pictures = StreamController<PreviewPicture>.broadcast();
    addTearDown(pictures.close);
    await tester.pumpWidget(PartPreview(pictures: pictures.stream));
    expect(pictures.hasListener, isTrue);
    expect(find.byType(RawImage), findsNothing);
    for (final width in [4, 2]) {
      ui.Image? shown() =>
          tester.widgetList<RawImage>(find.byType(RawImage)).firstOrNull?.image;
      pictures.add(PreviewPicture(width, 1, Uint8List(width * 4)));
      // The engine makes a picture of it in its own time.
      for (var i = 0; i < 100 && shown()?.width != width; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect((shown()?.width, shown()?.height), (width, 1));
    }
    await tester.pumpWidget(const SizedBox());
    expect(pictures.hasListener, isFalse);
  });

  Widget capture(Future<LocalVideoTrack> Function() open) => Directionality(
    textDirection: TextDirection.ltr,
    child: CapturePreview(
      sourceId: '7',
      open: (options) {
        expect(options.deviceId, '7');
        expect(options.maxFrameRate, 10);
        return open();
      },
    ),
  );

  testWidgets('stops a capture that starts too late', (tester) async {
    final opened = Completer<LocalVideoTrack>();
    final screen = _FakeScreen();
    await tester.pumpWidget(capture(() => opened.future));
    await tester.pumpWidget(const SizedBox());
    opened.complete(screen);
    await tester.pump();
    expect(screen.stops, 1);
  });

  testWidgets('says that there is no preview', (tester) async {
    await tester.pumpWidget(capture(() => Future.error('gone')));
    await tester.pump();
    expect(find.text("The preview didn't start"), findsOneWidget);
  });
}
