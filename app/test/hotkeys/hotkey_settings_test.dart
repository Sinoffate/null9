import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkey_settings.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_held_keys_watcher.dart';
import 'fake_hotkey_watcher.dart';

void main() {
  late FakeHotkeyWatcher watcher;
  late VoiceInput voice;
  late Hotkeys hotkeys;

  const ctrlM = Hotkey(HoldKey.m, ctrl: true);

  Future<void> open(
    WidgetTester tester, {
    KeySystem system = KeySystem.x11,
    HotkeyChoices choices = const HotkeyChoices(),
    HoldTrigger? talkKey,
    VoiceMode mode = VoiceMode.voiceActivation,
  }) async {
    final talk = FakeWatcher();
    watcher = FakeHotkeyWatcher();
    voice = voiceFor(
      FakeCallService(),
      watcher: talk,
      settings: VoiceSettings(mode: mode, talkKey: talkKey),
    );
    hotkeys = Hotkeys(
      voice: voice,
      watchers: KeyWatchers(
        talk: talk,
        held: FakeHeldKeysWatcher(),
        hotkeys: watcher,
      ),
      save: (_) {},
      choices: choices,
    );
    addTearDown(voice.dispose);
    addTearDown(hotkeys.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HotkeySettings(hotkeys: hotkeys, system: system),
          ),
        ),
      ),
    );
  }

  Finder button(String name) => find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == name,
  );

  Future<void> set(WidgetTester tester, String name) async {
    await tester.ensureVisible(button(name));
    await tester.tap(button(name));
    await tester.pump();
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> held = const [],
  ]) async {
    for (final key in held) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyEvent(key);
    for (final key in held.reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await tester.pump(Hotkeys.afterChoosing);
  }

  testWidgets('sets, changes and clears a hotkey', (tester) async {
    await open(tester);
    expect(button('Clear the key for Mute or unmute'), findsNothing);
    await set(tester, 'Set a key for Mute or unmute');
    expect(
      find.text('Press a key or mouse button. Esc cancels.'),
      findsOneWidget,
    );
    await press(tester, LogicalKeyboardKey.keyM, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
    ]);
    expect(hotkeys.choices[HotkeyAction.mute]?.id, 'ctrl+shift+m');
    expect(find.text('Ctrl + Shift + M'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<Tooltip>()
          ?.message,
      'Change the key for Mute or unmute',
    );

    await set(tester, 'Clear the key for Mute or unmute');
    expect(hotkeys.choices[HotkeyAction.mute], isNull);
    expect(button('Set a key for Mute or unmute'), findsOneWidget);
  });

  testWidgets('says the action in the name of each button', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    for (final name in [
      'Set a key for Mute or unmute',
      'Change the key for Search',
      'Clear the key for Search',
    ]) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(name)),
        isSemantics(label: name, isButton: true, hasTapAction: true),
      );
    }
    semantics.dispose();
  });

  testWidgets('shows the keys that are held while it waits', (tester) async {
    await open(tester);
    await set(tester, 'Set a key for Leave the call');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftRight);
    await tester.pump();
    expect(find.text('Ctrl + Shift + …'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftRight);
    await tester.pump();
    expect(find.text('Ctrl + …'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await press(tester, LogicalKeyboardKey.escape);
  });

  testWidgets('Esc and Cancel change nothing', (tester) async {
    await open(tester);
    for (final cancel in [
      () => press(tester, LogicalKeyboardKey.escape),
      () => tester.tap(find.text('Cancel')),
    ]) {
      await set(tester, 'Change the key for Search');
      await cancel();
      await tester.pump(Hotkeys.afterChoosing);
      expect(find.text('Cancel'), findsNothing);
      expect(hotkeys.choices, const HotkeyChoices());
    }
  });

  testWidgets('a plain letter needs Ctrl or Alt', (tester) async {
    await open(tester);
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.keyM);
    expect(
      find.text("Add Ctrl or Alt, so that typing can't set this off."),
      findsOneWidget,
    );
    await press(tester, LogicalKeyboardKey.keyM, [LogicalKeyboardKey.altLeft]);
    expect(hotkeys.choices[HotkeyAction.mute]?.label, 'Alt + M');
  });

  testWidgets('Right Alt does not count', (tester) async {
    await open(tester);
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.keyM, [LogicalKeyboardKey.altRight]);
    expect(find.textContaining('Use the left Alt key'), findsOneWidget);
    expect(hotkeys.choices[HotkeyAction.mute], isNull);
    await press(tester, LogicalKeyboardKey.escape);
  });

  testWidgets('warns about a key that people press while writing', (
    tester,
  ) async {
    await open(
      tester,
      choices: const HotkeyChoices().having(
        HotkeyAction.mute,
        const Hotkey(HoldKey.home),
      ),
    );
    expect(find.textContaining('Home is also used in writing'), findsOneWidget);
  });

  testWidgets('a clash is asked about, and can be kept', (tester) async {
    await open(
      tester,
      choices: const HotkeyChoices().having(HotkeyAction.deafen, ctrlM),
    );
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.keyM, [
      LogicalKeyboardKey.controlLeft,
    ]);
    expect(
      find.text('Ctrl + M is already used for Deafen or undeafen.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep it there'));
    await tester.pump(Hotkeys.afterChoosing);
    expect(hotkeys.choices[HotkeyAction.deafen], ctrlM);
    expect(hotkeys.choices[HotkeyAction.mute], isNull);
  });

  testWidgets('a clash can take the key from the other', (tester) async {
    await open(
      tester,
      choices: const HotkeyChoices().having(HotkeyAction.deafen, ctrlM),
    );
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.keyM, [
      LogicalKeyboardKey.controlLeft,
    ]);
    await tester.tap(find.text('Use it here'));
    await tester.pump(Hotkeys.afterChoosing);
    expect(hotkeys.choices[HotkeyAction.deafen], isNull);
    expect(hotkeys.choices[HotkeyAction.mute], ctrlM);
    expect(find.text('Deafen or undeafen has no key now.'), findsOneWidget);
  });

  testWidgets('says what taking the talk key means', (tester) async {
    await open(tester, talkKey: HoldKey.f9, mode: VoiceMode.pushToTalk);
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.f9, [LogicalKeyboardKey.shiftLeft]);
    expect(
      find.text(
        "Shift + F9 is already used for Push to talk. Push to talk won't work "
        'until you choose another key.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Use it here'));
    await tester.pump(Hotkeys.afterChoosing);
    expect(voice.settings.talkKey, isNull);
    expect(hotkeys.choices[HotkeyAction.mute]?.id, 'shift+f9');
  });

  testWidgets('taking the talk key of a game leaves the normal one', (
    tester,
  ) async {
    await open(tester, talkKey: HoldKey.f8, mode: VoiceMode.pushToTalk);
    voice.useForGame(const GameVoice(talkKey: HoldKey.f9));
    await tester.pump();
    await set(tester, 'Set a key for Mute or unmute');
    await press(tester, LogicalKeyboardKey.f9, [LogicalKeyboardKey.shiftLeft]);
    await tester.tap(find.text('Use it here'));
    await tester.pump(Hotkeys.afterChoosing);
    expect(voice.settings.talkKey, HoldKey.f8);
    expect(find.text('Push to talk uses F8 now.'), findsOneWidget);
  });

  testWidgets('the talk key can be a key that is no hotkey', (tester) async {
    await open(tester);
    await set(tester, 'Set a key for Push to talk');
    await press(tester, LogicalKeyboardKey.controlLeft);
    expect(voice.settings.talkKey, HoldKey.controlLeft);
    await set(tester, 'Change the key for Push to talk');
    await press(tester, LogicalKeyboardKey.keyV);
    expect(voice.settings.talkKey, HoldKey.v);
    expect(find.textContaining('V also types'), findsOneWidget);
  });

  testWidgets('says that push to talk needs a key', (tester) async {
    const warning = "Push to talk won't work until you choose a key.";
    await open(tester, talkKey: HoldKey.f9, mode: VoiceMode.pushToTalk);
    expect(find.text(warning), findsNothing);
    await set(tester, 'Clear the key for Push to talk');
    expect(voice.settings.talkKey, isNull);
    expect(find.text(warning), findsOneWidget);
  });

  testWidgets('offers a mouse button only where one works', (tester) async {
    const both = 'Press a key or mouse button. Esc cancels.';
    const keyOnly = 'Press a key. Esc cancels.';
    for (final (system, name, text) in [
      (KeySystem.x11, 'Set a key for Mute or unmute', both),
      (KeySystem.x11, 'Change the key for Search', keyOnly),
      (KeySystem.wayland, 'Set a key for Mute or unmute', keyOnly),
      (KeySystem.wayland, 'Set a key for Push to talk', keyOnly),
    ]) {
      await open(tester, system: system);
      await set(tester, name);
      expect(find.text(text), findsOneWidget, reason: '$system $name');
      await press(tester, LogicalKeyboardKey.escape);
    }
  });

  testWidgets('takes a mouse button, but not to move around in Null9', (
    tester,
  ) async {
    await open(tester);
    Future<void> back() async {
      final mouse = await tester.startGesture(
        tester.getCenter(find.byType(HotkeySettings)),
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      await mouse.up();
      await tester.pump(Hotkeys.afterChoosing);
    }

    await set(tester, 'Set a key for Mute or unmute');
    await back();
    expect(hotkeys.choices[HotkeyAction.mute]?.trigger, HoldButton.back);
    await set(tester, 'Change the key for Search');
    await back();
    expect(find.textContaining('only takes keys'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
  });

  testWidgets('a key that the desktop keeps to itself counts too', (
    tester,
  ) async {
    await open(
      tester,
      system: KeySystem.wayland,
      choices: const HotkeyChoices().having(HotkeyAction.deafen, ctrlM),
    );
    await set(tester, 'Set a key for Mute or unmute');
    watcher.press('deafen');
    await tester.pump(Hotkeys.afterChoosing);
    expect(
      find.text('Ctrl + M is already used for Deafen or undeafen.'),
      findsOneWidget,
    );
  });

  testWidgets('resets after a question, and keeps the talk key', (
    tester,
  ) async {
    await open(
      tester,
      talkKey: HoldKey.f9,
      choices: const HotkeyChoices()
          .having(HotkeyAction.mute, ctrlM)
          .having(HotkeyAction.search, null),
    );
    await tester.ensureVisible(find.text('Reset hotkeys'));
    await tester.tap(find.text('Reset hotkeys'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Everything in a call, your whispers and your sounds will have no key. '
        'Next channel, previous channel and search go back to Alt + Down, '
        'Alt + Up and Ctrl + K. Push to talk stays as it is.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Reset hotkeys'));
    await tester.pumpAndSettle();
    expect(hotkeys.choices, const HotkeyChoices());
    expect(voice.settings.talkKey, HoldKey.f9);
  });

  testWidgets('resetting during a game keeps the normal talk key too', (
    tester,
  ) async {
    await open(tester, talkKey: HoldKey.k, choices: const HotkeyChoices.none());
    voice.useForGame(const GameVoice(talkKey: HoldKey.f9));
    await tester.pump();
    await tester.ensureVisible(find.text('Reset hotkeys'));
    await tester.tap(find.text('Reset hotkeys'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Reset hotkeys'));
    await tester.pumpAndSettle();
    expect(hotkeys.choices[HotkeyAction.search], isNull);
    expect(voice.normalKey, HoldKey.k);
  });

  group('says what will not work', () {
    const outside =
        'These work during a call, also while another app is in front.';

    testWidgets('on X11', (tester) async {
      await open(tester);
      expect(find.text(outside), findsOneWidget);
      expect(
        find.text(
          'They stop while the screen is locked. With a separate lock program, '
          'such as i3lock, they keep working.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('on Windows', (tester) async {
      await open(tester, system: KeySystem.windows);
      expect(find.textContaining('administrator'), findsOneWidget);
    });

    testWidgets('on a desktop without a shortcut service', (tester) async {
      await open(tester, system: KeySystem.wayland);
      watcher.results[ctrlM.id] = const CannotWatch(
        CannotWatchReason.noShortcutService,
      );
      await hotkeys.change(
        const HotkeyChoices().having(HotkeyAction.mute, ctrlM),
      );
      await tester.pump();
      expect(find.text(outside), findsNothing);
      expect(find.text('These work during a call.'), findsOneWidget);
      expect(find.textContaining('only while Null9 is in'), findsOneWidget);
    });

    testWidgets('and shows the key that the desktop chose', (tester) async {
      await open(tester, system: KeySystem.wayland);
      watcher.results[ctrlM.id] = const Watching(chosenByDesktop: 'Alt + F10');
      await hotkeys.change(
        const HotkeyChoices().having(HotkeyAction.mute, ctrlM),
      );
      await tester.pump();
      expect(find.text('Alt + F10'), findsOneWidget);
      expect(find.text('Ctrl + M'), findsNothing);
    });

    testWidgets('and that the desktop refused', (tester) async {
      await open(tester, system: KeySystem.wayland);
      watcher.results[ctrlM.id] = const Refused();
      await hotkeys.change(
        const HotkeyChoices().having(HotkeyAction.mute, ctrlM),
      );
      await tester.pump();
      expect(find.text('Your desktop did not allow Ctrl + M.'), findsOneWidget);
    });
  });
}
