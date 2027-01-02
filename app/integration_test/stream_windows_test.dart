// Opens real windows with a moving picture in them, on Windows and on Linux with X11.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' as kit;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:material_ui/material_ui.dart';
import 'package:null9/stream_details/hover_panel.dart';
import 'package:null9/stream_windows/stream_picture.dart';
import 'package:null9/stream_windows/stream_source.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/stream_windows/window_system.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

/// This computer's own screen, as if someone shared it.
class _OwnScreen extends ChangeNotifier implements StreamSource {
  _OwnScreen(this._track);

  final kit.LocalVideoTrack _track;
  @override
  StreamEnd? end;
  @override
  Object get id => 'screen';
  @override
  String get name => 'Mako';
  @override
  String get title => screenTitle(name);
  @override
  Listenable get changes => this;
  @override
  String? get waiting => null;
  @override
  Widget picture() => kit.VideoTrackRenderer(_track);
  @override
  bool get isPointing => false;
  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => [
    HoverPanel(
      label: 'Details',
      icon: Icons.info_outline,
      onOpen: onHold,
      builder: (_) => const Text('the details'),
    ),
  ];

  @override
  Widget? side({required VoidCallback onClose}) => null;

  void finish() {
    end = const StreamEnd.now();
    notifyListeners();
  }
}

void main() {
  // Left to itself, the test stops when the real mouse is over a window that
  // is just opening or closing.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;

  testWidgets('a stream moves to a window of its own and back', (tester) async {
    final screens = await rtc.desktopCapturer.getSources(
      types: [rtc.SourceType.Screen],
    );
    final track = await kit.LocalVideoTrack.createScreenShareTrack(
      kit.ScreenShareCaptureOptions(sourceId: screens.first.id),
    );
    final source = _OwnScreen(track);
    final windows = StreamWindows(DesktopWindows.forThisSystem());

    Future<void> wait(int seconds) async {
      for (var i = 0; i < seconds * 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (_, child) =>
            StreamWindowsLayer(windows: windows, child: child!),
        home: Scaffold(body: StreamPicture(source: source)),
      ),
    );
    await wait(2);
    final views = tester.platformDispatcher.views.length;

    await tester.tap(find.byTooltip('Open in its own window'));
    await wait(2);
    expect(tester.platformDispatcher.views.length, views + 1);
    expect(find.text('Show it here'), findsOneWidget);

    // What a control opens is in the same window as the control.
    final icon = find.byIcon(Icons.info_outline);
    final window = View.of(tester.element(find.byTooltip('Full screen')));
    await tester.tap(
      find.byElementPredicate(
        (one) => icon.evaluate().contains(one) && View.of(one) == window,
      ),
    );
    await wait(1);
    expect(View.of(tester.element(find.text('the details'))), window);
    await wait(int.parse(Platform.environment['NULL9_TEST_HOLD'] ?? '0'));

    await tester.tap(find.text('Show it here'));
    await wait(1);
    expect(tester.platformDispatcher.views.length, views);

    await tester.tap(find.byTooltip('Full screen'));
    await wait(2);
    final size = tester.platformDispatcher.views.last.physicalSize;
    // Not the view's own display, which Flutter does not know on Linux.
    expect(
      tester.platformDispatcher.displays.map((display) => display.size),
      contains(size),
    );

    source.finish();
    await wait(1);
    expect(tester.platformDispatcher.views.length, views);
    await track.stop();
  });
}
