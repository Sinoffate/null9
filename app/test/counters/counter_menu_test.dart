import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart' show Scrollable, Tooltip;
import 'package:null9/api/models.dart';
import 'package:null9/counters/counter_row.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/voice_pages.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';

/// Hotkeys, the text file and the own stream, from the menu of a counter.
void main() {
  const more = CounterHotkey('d', CounterStep.more);
  const less = CounterHotkey('d', CounterStep.less);
  const deaths = Counter(id: 'd', name: 'Deaths', number: 47);

  late OpenApp it;
  late Hotkeys hotkeys;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    it.api
      ..serverList = [serverWith(hasCounters: true, hasPins: true)]
      ..counterLists['netcode'] = const [deaths]
      ..counterLists['room'] = const [deaths];
  });

  Future<void> openMenu(WidgetTester tester, {bool onWayland = false}) async {
    hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
        onChosen: onWayland
            ? ({required talkKey, required held, required hotkeys}) {}
            : null,
      ),
      save: (_) {},
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.text('Counters'));
    await tapOn(tester, find.byTooltip('Options of Deaths'));
  }

  /// Answers where the folder for documents is.
  void documentsAt(WidgetTester tester, String? path) {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (_) async => path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  group('hotkeys', () {
    testDesktop('none is set at first, and both can be', (tester) async {
      await openMenu(tester);
      expect(find.text('None'), findsOneWidget);
      await tapOn(tester, find.text('Hotkeys…'));
      expect(find.text('Hotkeys for Deaths'), findsOneWidget);
      expect(find.text('Add one'), findsOneWidget);
      expect(find.text('Take one away'), findsOneWidget);
      expect(
        find.text('On this desktop they work only during a call.'),
        findsNothing,
      );
      await tapOn(tester, find.text('Set').first);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(hotkeys.choices[more], const Hotkey(HoldKey.f9));
      expect(hotkeys.choices[less], isNull);
      await tapOn(tester, button('Done'));
      // So that the desktop and the settings can say what it is for.
      expect(it.app.keptCounters!.nameOf('d'), 'Deaths');
      await tapOn(tester, find.byTooltip('Options of Deaths'));
      expect(find.text('F9'), findsOneWidget);
    });

    testDesktop('a Wayland desktop says that they need a call', (tester) async {
      await openMenu(tester, onWayland: true);
      await tapOn(tester, find.text('Hotkeys…'));
      final note = find.text('On this desktop they work only during a call.');
      expect(note, findsOneWidget);
      // With a key for screenshots, the desktop is asked for all keys at any time.
      hotkeys.takesScreenshots = true;
      await hotkeys.change(
        hotkeys.choices.having(
          HotkeyAction.screenshot,
          const Hotkey(HoldKey.f10),
        ),
      );
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testDesktop('without a key nothing is kept', (tester) async {
      await openMenu(tester);
      await tapOn(tester, find.text('Hotkeys…'));
      await tapOn(tester, button('Done'));
      expect(it.app.keptCounters!.nameOf('d'), isNull);
    });

    testDesktop('the keys go with the counter', (tester) async {
      await openMenu(tester);
      await tapOn(tester, find.text('Hotkeys…'));
      await tapOn(tester, find.text('Set').first);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Done'));
      it.live.push({
        'type': 'counters',
        'server_id': 's1',
        'channel_id': 'netcode',
        'counters': <Object>[],
      });
      await tester.pumpAndSettle();
      expect(hotkeys.choices[more], isNull);
    });

    testDesktop('not for one that went while the window was open', (
      tester,
    ) async {
      await openMenu(tester);
      await tapOn(tester, find.text('Hotkeys…'));
      it.live.push({
        'type': 'counters',
        'server_id': 's1',
        'channel_id': 'netcode',
        'counters': <Object>[],
      });
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Set').first);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(hotkeys.choices[more], isNotNull);
      await tapOn(tester, button('Done'));
      expect(hotkeys.choices[more], isNull);
    });

    testDesktop('the settings list those with a key, and clear them', (
      tester,
    ) async {
      await openMenu(tester);
      await tapOn(tester, find.text('Hotkeys…'));
      await tapOn(tester, find.text('Set').first);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Done'));
      // Someone else who signs in on this computer has one too.
      const other = CounterHotkey('o', CounterStep.more);
      it.settings.setChoice(
        'counters.tess',
        '[{"id":"o","channel":"c","name":"Secret","hotkey":true}]',
      );
      await hotkeys.change(
        hotkeys.choices.having(other, const Hotkey(HoldKey.f8)),
      );
      await tapOn(tester, find.text('Settings'));
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(SettingsList),
          matching: find.text('Hotkeys'),
        ),
      );
      final row = find.text('One more for Deaths');
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find
            .descendant(
              of: find.byType(HotkeysPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Your counters'), findsOneWidget);
      expect(find.text('One less for Deaths'), findsNothing);
      expect(find.text('One more for a counter'), findsOneWidget);
      expect(find.textContaining('Secret'), findsNothing);
      await tapOn(
        tester,
        find.byWidgetPredicate(
          (one) =>
              one is Tooltip &&
              one.message == 'Clear the key for One more for Deaths',
        ),
      );
      expect(hotkeys.choices[more], isNull);
      expect(row, findsNothing);
      expect(hotkeys.choices[other], isNotNull);
    });

    testDesktop('not without the right to count', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: {'view_channel'},
          hasCounters: true,
          hasPins: true,
        ),
      ];
      await openMenu(tester);
      expect(find.text('Hotkeys…'), findsNothing);
      expect(find.text('Text file for OBS…'), findsOneWidget);
    });
  });

  group('the text file', () {
    testDesktop('is kept until it is stopped', (tester) async {
      final home = Directory.systemTemp.createTempSync('obs');
      addTearDown(() => home.deleteSync(recursive: true));
      documentsAt(tester, home.path);
      await openMenu(tester);
      await tapOn(tester, find.text('Text file for OBS…'));
      expect(find.text('Deaths: 47'), findsOneWidget);
      final path = [
        'Documents',
        'Null9',
        'Deaths.txt',
      ].join(Platform.pathSeparator);
      expect(find.text(path), findsOneWidget);
      await tapOn(tester, find.text('Only the number'));
      await tester.tap(button('Keep the file'));
      final file = File(
        [home.path, 'Null9', 'Deaths.txt'].join(Platform.pathSeparator),
      );
      for (var i = 0; i < 50 && find.text(path).evaluate().isNotEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(file.readAsStringSync(), '47');
      expect(find.text(path), findsNothing);
      await tapOn(tester, find.byTooltip('Options of Deaths'));
      await tapOn(tester, find.text('Stop the text file'));
      expect(it.app.keptCounters!.fileOf('d'), isNull);
    });

    testDesktop('the window says why it does not work', (tester) async {
      documentsAt(tester, null);
      await openMenu(tester);
      await tapOn(tester, find.text('Text file for OBS…'));
      await tapOn(tester, button('Keep the file'));
      expect(
        find.textContaining('This computer has no folder for documents.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Cancel'));
      expect(it.app.keptCounters!.fileOf('d'), isNull);
    });
  });

  testDesktop('a counter of another channel is not for a stream', (
    tester,
  ) async {
    await openMenu(tester);
    expect(find.byType(CounterRow), findsOneWidget);
    expect(find.textContaining('my stream'), findsNothing);
  });
}
