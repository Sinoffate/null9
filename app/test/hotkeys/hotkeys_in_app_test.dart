import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkey_settings.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/run_timer.dart';
import 'package:null9/share_check/share_advice.dart';
import 'package:null9/ui/share_dialog.dart';

import '../fake_null9_api.dart';
import '../permissions/open_app.dart';
import '../type_to_talk/fake_speech.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_held_keys_watcher.dart';
import 'fake_hotkey_watcher.dart';

/// The hotkeys on the app's real screens. The channels of [OpenApp] are listed as netcode,
/// Staff room and roadmap.
void main() {
  late OpenApp app;
  late FakeHotkeyWatcher watcher;
  late int raised;
  void Function({required bool worked})? counted;

  Future<void> open(
    WidgetTester tester, {
    ServerDetails? server,
    bool hasSigns = false,
  }) async {
    app = OpenApp()
      ..counted = counted
      ..speech = FakeSpeech();
    if (hasSigns) {
      app.settings
        ..isTestVersion = true
        ..triesLater = true;
      app.api.grant = CallGrant(
        url: 'wss://calls.example',
        token: FakeNull9Api.callToken('ann:1'),
        hasSigns: true,
      );
    }
    if (server != null) app.api.serverList = [server];
    watcher = FakeHotkeyWatcher();
    raised = 0;
    const window = MethodChannel('null9/window');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      window,
      (call) async => call.method == 'raise' ? raised++ : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        window,
        null,
      ),
    );
    final hotkeys = app.hotkeys = Hotkeys(
      voice: app.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: watcher,
      ),
      save: (_) {},
      choices: const HotkeyChoices().having(
        HotkeyAction.mute,
        const Hotkey(HoldKey.m, ctrl: true),
      ),
    );
    addTearDown(hotkeys.dispose);
    await app.open(tester);
  }

  void inCall({
    CallPhase phase = CallPhase.inCall,
    bool isMuted = false,
    bool isDeafened = false,
    List<CallShare> shares = const [],
  }) => app.calls.state.value = CallState(
    phase: phase,
    isMuted: isMuted,
    isDeafened: isDeafened,
    shares: shares,
  );

  Future<void> press(WidgetTester tester, HotkeyAction action) async {
    watcher.press(action.name);
    await tester.pumpAndSettle();
  }

  Future<void> keys(
    WidgetTester tester,
    LogicalKeyboardKey held,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyDownEvent(held);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(held);
    await tester.pumpAndSettle();
  }

  Future<void> next(WidgetTester tester) =>
      keys(tester, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.arrowDown);
  Future<void> previous(WidgetTester tester) =>
      keys(tester, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.arrowUp);

  CallState state() => app.calls.state.value;

  testDesktop('mute and deafen as their buttons do', (tester) async {
    await open(tester);
    inCall();
    await press(tester, HotkeyAction.mute);
    expect(state().isMuted, isTrue);
    await press(tester, HotkeyAction.mute);
    expect(state().isMuted, isFalse);
    await press(tester, HotkeyAction.deafen);
    expect(state().isDeafened, isTrue);
    await press(tester, HotkeyAction.mute);
    expect((state().isDeafened, state().isMuted), (false, false));
    await press(tester, HotkeyAction.deafen);
    await press(tester, HotkeyAction.deafen);
    expect(state().isDeafened, isFalse);
    expect(raised, 0);
  });

  testDesktop('the run timer hears its hotkeys during a call', (tester) async {
    await open(tester);
    inCall();
    app.app.openRun.open(Run(id: 'a', name: 'Lantern Road'));
    watcher.press(RunHotkey.split.id);
    await tester.pumpAndSettle();
    expect(app.app.openRun.timer!.phase, RunPhase.running);
    watcher.press(RunHotkey.stop.id);
    await tester.pumpAndSettle();
    expect(app.app.openRun.timer!.phase, RunPhase.finished);
  });

  testDesktop('the run timer hears them without a call too', (tester) async {
    await open(tester);
    await app.app.hotkeys!.change(
      app.app.hotkeys!.choices.having(
        RunHotkey.split,
        const Hotkey(HoldKey.f10),
      ),
    );
    app.app.openRun.open(Run(id: 'a', name: 'Lantern Road'));
    await tester.pumpAndSettle();
    expect(watcher.watching, contains(RunHotkey.split.id));
    watcher.press(RunHotkey.split.id);
    await tester.pumpAndSettle();
    expect(app.app.openRun.timer!.phase, RunPhase.running);
  });

  testDesktop('raise a hand and start a break with a game in front', (
    tester,
  ) async {
    await open(tester, hasSigns: true);
    await tapOn(tester, find.text('Staff room'));
    await press(tester, HotkeyAction.hand);
    expect(app.api.log.last, 'hand room true');
    await press(tester, HotkeyAction.hand);
    expect(app.api.log.last, 'hand room false');
    await press(tester, HotkeyAction.rest);
    expect(app.api.log.last, 'break room true');
    expect(state().isMuted, isTrue);
    await press(tester, HotkeyAction.rest);
    expect(app.api.log.last, 'break room false');
    expect(state().isMuted, isTrue);
    expect(raised, 0);
  });

  testDesktop('nobody unmutes past a moderator', (tester) async {
    await open(tester);
    app.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      isMuted: true,
      maySpeak: false,
    );
    await press(tester, HotkeyAction.mute);
    expect(state().isMuted, isTrue);
  });

  testDesktop('nor when the server says they are muted in the channel', (
    tester,
  ) async {
    await open(
      tester,
      server: serverWith().withChannels(const [
        Channel(
          id: 'room',
          name: 'Staff room',
          kind: ChannelKind.voice,
          permissions: all,
          isMutedHere: true,
        ),
      ]),
    );
    await app.session.joinCall(app.session.server!.channels.single);
    await tester.pumpAndSettle();
    expect(state().isMuted, isTrue);
    await press(tester, HotkeyAction.mute);
    expect(state().isMuted, isTrue);
  });

  testDesktop('mute works over a dialog, and by a key in the window', (
    tester,
  ) async {
    await open(tester);
    watcher.results['ctrl+m'] = const CannotWatch(
      CannotWatchReason.noShortcutService,
    );
    inCall();
    await tester.pumpAndSettle();
    await tapOn(tester, find.byTooltip('Add a server'));
    await keys(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyM);
    expect(state().isMuted, isTrue);
  });

  group('a counter', () {
    const more = CounterHotkey('d', CounterStep.more);

    Future<List<bool>> openWithSounds(WidgetTester tester) async {
      final heard = <bool>[];
      counted = ({required worked}) => heard.add(worked);
      await open(tester);
      await app.app.hotkeys!.change(
        app.app.hotkeys!.choices.having(more, const Hotkey(HoldKey.f10)),
      );
      await tester.pumpAndSettle();
      return heard;
    }

    testDesktop('counts without a call, and says so by ear', (tester) async {
      final heard = await openWithSounds(tester);
      watcher.press(more.id);
      await tester.pumpAndSettle();
      expect(app.api.log, contains('count d more'));
      expect(heard, [true]);
    });

    testDesktop('says by ear that the server refused', (tester) async {
      final heard = await openWithSounds(tester);
      app.api.failure = const ApiException(ApiProblem.conflict, 'No more.');
      watcher.press(more.id);
      await tester.pumpAndSettle();
      expect(heard, [false]);
      app.api.failure = null;
    });

    testDesktop('is not counted later when there is no connection', (
      tester,
    ) async {
      final heard = await openWithSounds(tester);
      app.live
        ..failure = ApiException.offline
        ..drop();
      await tester.pump();
      watcher.press(more.id);
      await tester.pump();
      expect(heard, [false]);
      expect(app.api.log, isNot(contains('count d more')));
      app.live.failure = null;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(app.api.log, isNot(contains('count d more')));
    });
  });

  testDesktop('leave the call', (tester) async {
    await open(tester);
    inCall();
    await press(tester, HotkeyAction.leave);
    expect(app.calls.leaveCount, 1);
    expect(state().phase, CallPhase.idle);
  });

  testDesktop('type to talk brings the window to the front, with the cursor', (
    tester,
  ) async {
    await open(tester);
    await app.session.joinCall(
      app.session.server!.channels.firstWhere(
        (channel) => channel.kind == ChannelKind.voice,
      ),
    );
    inCall();
    await press(tester, HotkeyAction.typeToTalk);
    expect(find.text('Say it'), findsNothing);
    expect(raised, 0);
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
    for (var i = 0; i < 2; i++) {
      await press(tester, HotkeyAction.typeToTalk);
      expect(raised, i + 1);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Type what to say'),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      field.focusNode!.unfocus();
      await tester.pump();
    }
  });

  testDesktop('sharing brings the window to the front and opens one picker', (
    tester,
  ) async {
    await open(tester);
    inCall();
    await press(tester, HotkeyAction.share);
    expect(raised, 1);
    expect(find.byType(ShareDialog), findsOneWidget);
    expect(app.calls.shared, isNull);
    await press(tester, HotkeyAction.share);
    expect(find.byType(ShareDialog), findsOneWidget);
    expect(raised, 2);
    await tapOn(tester, find.text('Cancel'));
    await press(tester, HotkeyAction.share);
    expect(find.byType(ShareDialog), findsOneWidget);
  });

  testDesktop('sharing starts with the last settings, but no source', (
    tester,
  ) async {
    final aims = find.byType(RadioGroup<ShareAim>);
    ShareAim? aim() => tester.widget<RadioGroup<ShareAim>>(aims).groupValue;
    await open(tester);
    inCall();
    await press(tester, HotkeyAction.share);
    expect(aim(), ShareAim.motion);
    await tester.ensureVisible(aims);
    await tapOn(tester, find.text('Sharp text, for code and documents'));
    await tester.ensureVisible(find.text('Notes'));
    await tapOn(tester, find.text('Notes'));
    await tapOn(tester, find.text('Share Notes'));
    expect(app.calls.shared?.name, 'Notes');
    await press(tester, HotkeyAction.share);
    await press(tester, HotkeyAction.share);
    expect(aim(), ShareAim.detail);
    expect(find.text('Share Notes'), findsNothing);
  });

  testDesktop('sharing stops at once, behind the other app', (tester) async {
    await open(tester);
    inCall(
      shares: const [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await press(tester, HotkeyAction.share);
    expect(state().shares, isEmpty);
    expect(find.byType(ShareDialog), findsNothing);
    expect(raised, 0);
  });

  testDesktop('nothing is shared while the call reconnects', (tester) async {
    await open(tester);
    inCall(phase: CallPhase.reconnecting);
    await press(tester, HotkeyAction.share);
    expect(find.byType(ShareDialog), findsNothing);
    expect(raised, 0);
  });

  testDesktop('channels change in the order of the list', (tester) async {
    await open(tester);
    final seen = [app.session.channel!.id];
    for (var i = 0; i < 3; i++) {
      await next(tester);
      seen.add(app.session.channel!.id);
    }
    expect(seen, ['netcode', 'room', 'roadmap', 'netcode']);
    expect(app.calls.joined, isNull);
    await previous(tester);
    expect(app.session.channel!.id, 'roadmap');
  });

  testDesktop('channels also change while someone writes', (tester) async {
    await open(tester);
    await tapOn(tester, find.byType(EditableText).last);
    await next(tester);
    expect(app.session.channel!.id, 'room');
  });

  testDesktop('channels stay where they are behind a dialog or settings', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.byTooltip('Add a server'));
    await next(tester);
    expect(app.session.channel!.id, 'netcode');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Server settings'));
    await next(tester);
    expect(app.session.channel!.id, 'netcode');
    expect(find.byTooltip('Close server settings'), findsOneWidget);
  });

  testDesktop('search opens, but not behind a dialog', (tester) async {
    await open(tester);
    Future<void> search() =>
        keys(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyK);
    await tapOn(tester, find.byTooltip('Add a server'));
    await search();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close search'), findsNothing);
    await search();
    expect(find.byTooltip('Close search'), findsOneWidget);
  });

  testDesktop('the settings have a page for them', (tester) async {
    await open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Hotkeys'));
    expect(find.byType(HotkeySettings), findsOneWidget);
    expect(find.text('Ctrl + M'), findsOneWidget);
    // Choosing a key must not also press it.
    await tapOn(tester, find.text('Set').last);
    await keys(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyK);
    expect(find.byTooltip('Close search'), findsNothing);
  });

  testWidgets('a phone has no page for them', (tester) async {
    await (app = OpenApp()).open(tester, size: phone);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    expect(find.text('Hotkeys'), findsNothing);
    expect(find.text('Voice and sound'), findsOneWidget);
  });
}
