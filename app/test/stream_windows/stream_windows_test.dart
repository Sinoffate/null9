import 'dart:async';

import 'package:flutter/gestures.dart'
    show kDoubleTapMinTime, kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/stream_windows/stream_picture.dart';
import 'package:null9/stream_windows/stream_source.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_call_service.dart';
import 'fake_windows.dart';

const _share = CallShare(
  id: 's',
  name: 'Mako',
  isMine: false,
  isEncrypted: true,
);

void main() {
  late FakeCallService calls;
  late FakeWindows system;
  late StreamWindows windows;
  late CallShareSource source;
  final picture = find.text('picture s');
  final inApp = find.text('Show it here');

  void change({
    CallPhase phase = CallPhase.inCall,
    List<CallShare> shares = const [_share],
  }) => calls.state.value = CallState(phase: phase, shares: shares);

  Future<void> show(WidgetTester tester, {bool hasWindows = true}) async {
    calls = FakeCallService();
    change();
    system = FakeWindows(tester);
    windows = StreamWindows(hasWindows ? system : null);
    source = CallShareSource(calls, _share);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (_, child) =>
            StreamWindowsLayer(windows: windows, child: child!),
        home: Scaffold(body: StreamPicture(source: source)),
      ),
    );
  }

  Future<void> press(WidgetTester tester, String tip) async {
    await tester.tap(find.byTooltip(tip));
    await tester.pumpAndSettle();
  }

  testWidgets('a stream moves to its own window and back', (tester) async {
    await show(tester);
    expect(picture, findsOneWidget);
    await press(tester, 'Open in its own window');
    expect(system.log, ["open Mako's screen"]);
    // Only in the window, so that the picture is not drawn twice.
    expect(picture, findsOneWidget);
    expect(tester.viewOf(picture).viewId, system.opened.keys.single);

    await tester.tap(inApp);
    await tester.pumpAndSettle();
    expect(system.log.last, 'close');
    expect(tester.viewOf(picture), tester.view);
  });

  testWidgets('a window can be closed by the person', (tester) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    system.askToClose(system.opened.keys.single);
    // The engine must still have the view while something is drawn in it.
    expect(system.opened, hasLength(1));
    await tester.pumpAndSettle();
    expect(system.opened, isEmpty);
    expect(inApp, findsNothing);
  });

  testWidgets('a window goes on when the app shows something else', (
    tester,
  ) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    final context = tester.element(inApp);
    unawaited(
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Text('chat')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);
    expect(picture, findsOneWidget);
  });

  testWidgets('a window opened in full screen closes with it', (tester) async {
    await show(tester);
    await press(tester, 'Full screen');
    expect(system.log, ["open Mako's screen in full screen"]);
    await press(tester, 'Leave full screen');
    expect(system.log.last, 'close');
    expect(system.opened, isEmpty);
  });

  testWidgets('keys and a double click change full screen', (tester) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(system.log.last, 'full screen true');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(system.log.last, 'full screen false');
    // Escape does not close a window.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(system.opened, hasLength(1));

    await tester.tap(picture);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(picture);
    await tester.pumpAndSettle();
    expect(system.log.last, 'full screen true');
  });

  testWidgets('the controls go away until the mouse moves', (tester) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byTooltip('Full screen'),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(opacity(), 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(opacity(), 0);
    await tester.tap(picture);
    await tester.pump(kDoubleTapTimeout);
    await tester.pump();
    expect(opacity(), 1);
  });

  testWidgets('the details open in the window, and keep the controls there', (
    tester,
  ) async {
    await show(tester);
    calls.details = const StreamDetails(isMine: false, width: 640, height: 360);
    await press(tester, 'Open in its own window');
    // The one in the app is still there too, if the page has one.
    final icon = find.byIcon(Icons.info_outline);
    expect(tester.viewOf(icon).viewId, system.opened.keys.single);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    final size = find.text('640 × 360');
    expect(tester.viewOf(size).viewId, system.opened.keys.single);
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(of: icon, matching: find.byType(AnimatedOpacity)),
        )
        .opacity;
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(opacity(), 1);

    // Only the details close, and the window stays in full screen.
    await press(tester, 'Full screen');
    await tester.tap(icon);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(size, findsNothing);
    expect(system.log.last, 'full screen true');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(opacity(), 0);
  });

  testWidgets('a window says that the stream ended, and closes', (
    tester,
  ) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    change(shares: const []);
    await tester.pump();
    expect(find.text('Mako stopped sharing'), findsOneWidget);
    expect(system.opened, hasLength(1));
    await tester.pump(StreamWindows.goodbye);
    await tester.pumpAndSettle();
    expect(system.opened, isEmpty);
  });

  testWidgets('a window closes at once when the person leaves the call', (
    tester,
  ) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    change(phase: CallPhase.idle, shares: const []);
    await tester.pumpAndSettle();
    expect(system.opened, isEmpty);
  });

  testWidgets('a window waits while the call reconnects', (tester) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    change(phase: CallPhase.reconnecting, shares: const []);
    await tester.pump(StreamWindows.goodbye);
    expect(find.text('Reconnecting'), findsOneWidget);
    change();
    await tester.pump();
    expect(picture, findsOneWidget);
    expect(system.opened, hasLength(1));
  });

  testWidgets('nothing is shown before encryption is checked', (tester) async {
    await show(tester);
    await press(tester, 'Open in its own window');
    change(
      shares: const [
        CallShare(id: 's', name: 'Mako', isMine: false, isEncrypted: false),
      ],
    );
    await tester.pump();
    expect(picture, findsNothing);
    expect(
      find.text('Checking encryption on what Mako shares'),
      findsOneWidget,
    );
    calls.state.value = CallState(
      phase: CallPhase.inCall,
      shares: calls.state.value.shares,
      overdue: const {'s'},
    );
    await tester.pump();
    expect(picture, findsNothing);
    expect(find.text('Screen off, encryption not confirmed'), findsOneWidget);
  });

  testWidgets('a stream that ends while its window opens leaves none', (
    tester,
  ) async {
    await show(tester);
    final hold = system.holdOpen = Completer();
    await press(tester, 'Open in its own window');
    change(phase: CallPhase.idle, shares: const []);
    await tester.pump();
    hold.complete();
    await tester.pumpAndSettle();
    expect(system.log, ["open Mako's screen", 'close']);
    expect(system.opened, isEmpty);
  });

  testWidgets('the app says when no window can be opened', (tester) async {
    await show(tester);
    system.failure = PlatformException(code: 'open');
    await press(tester, 'Open in its own window');
    expect(find.text("The window couldn't be opened"), findsOneWidget);
    expect(picture, findsOneWidget);
  });

  testWidgets('a phone fills its screen inside the app', (tester) async {
    await show(tester, hasWindows: false);
    expect(find.byTooltip('Open in its own window'), findsNothing);
    await press(tester, 'Full screen');
    expect(find.byTooltip('Leave full screen'), findsOneWidget);
    await press(tester, 'Leave full screen');
    expect(find.byTooltip('Full screen'), findsOneWidget);

    await press(tester, 'Full screen');
    change(shares: const []);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Leave full screen'), findsNothing);
  });
}
