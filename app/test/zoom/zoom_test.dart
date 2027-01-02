import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/zoom/zoom_settings.dart';

import '../fake_call_service.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  late OpenApp it;
  late FakeHeldKeysWatcher held;

  Future<void> open(WidgetTester tester, {bool triesLater = true}) async {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = triesLater;
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: held = FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
      choices: const HotkeyChoices().having(
        HotkeyAction.zoom,
        const Hotkey(HoldKey.f9),
      ),
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester);
  }

  Future<void> share(
    WidgetTester tester, {
    Zooming zooming = Zooming.off,
  }) async {
    final room = it.session.server!.channels.firstWhere(
      (channel) => channel.id == 'room',
    );
    await it.session.joinCall(room);
    await tester.pumpAndSettle();
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      zooming: zooming,
      shares: const [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    it.calls.watching.state.value = const WatchState(
      own: OwnShareState(channelId: 'room'),
    );
    await tester.pumpAndSettle();
  }

  Zooming now() => it.calls.state.value.zooming;
  final zoomIn = find.text('Zoom in');
  final zoomOut = find.text('Zoom out');

  testDesktop('zooms in and out with the button', (tester) async {
    await open(tester);
    await share(tester);
    await tester.tap(zoomIn);
    await tester.pumpAndSettle();
    expect(now(), Zooming.on);
    await tester.tap(zoomOut);
    await tester.pumpAndSettle();
    expect(now(), Zooming.off);
  });

  testDesktop('zooms in while the key is held, as far as anyone knows', (
    tester,
  ) async {
    await open(tester);
    await share(tester);
    for (final end in [HeldSign.up, HeldSign.unsure]) {
      held.say('zoom', HeldSign.down);
      expect(now(), Zooming.on);
      held.say('zoom', end);
      expect(now(), Zooming.off, reason: '$end');
    }
  });

  testDesktop('is only there where it works', (tester) async {
    await open(tester);
    await share(tester, zooming: Zooming.impossible);
    expect(find.text('Cover'), findsOneWidget);
    expect(zoomIn, findsNothing);
    held.say('zoom', HeldSign.down);
    expect(now(), Zooming.impossible);
  });

  testDesktop('is not there for who does not try it', (tester) async {
    await open(tester, triesLater: false);
    await share(tester);
    expect(zoomIn, findsNothing);
    held.say('zoom', HeldSign.down);
    expect(now(), Zooming.off);
  });

  testDesktop('enlarges a stream without a call', (tester) async {
    await open(tester);
    it.calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'room',
      isEncrypted: true,
      zooming: Zooming.off,
    );
    await tester.pumpAndSettle();
    expect(zoomIn, findsOneWidget);
    held.say('zoom', HeldSign.down);
    await tester.pumpAndSettle();
    expect(it.calls.streaming.state.value.zooming, Zooming.on);
    expect(zoomOut, findsOneWidget);
  });

  group('The settings say why it does not work', () {
    const wayland = ShareSupport(
      screens: true,
      windows: true,
      desktopAsks: true,
      desktopOffers: true,
      encodesOnCard: true,
    );
    const windows = ShareSupport(
      screens: true,
      windows: true,
      encodesOnCard: true,
    );
    const x11 = ShareSupport(screens: true, windows: true);
    for (final (support, works, words) in [
      (wayland, false, 'does not tell Null9 where your mouse is'),
      (windows, false, 'no graphics card that can encode'),
      (windows, true, 'while the processor encodes'),
      (x11, false, 'It needs GNOME or KDE under Wayland'),
      (wayland, true, null),
    ]) {
      testWidgets('$words', (tester) async {
        final calls = FakeCallService(shareSupport: support)..zooms = works;
        await tester.pumpWidget(
          MaterialApp(
            theme: Palette.of(Look.standard).theme,
            home: Scaffold(body: ZoomSettings(calls: calls)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('twice as large'), findsOneWidget);
        expect(find.byType(Text), findsNWidgets(words == null ? 2 : 3));
        if (words != null) expect(find.textContaining(words), findsOneWidget);
      });
    }
  });
}
