import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/run_timer/open_run.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/run_setup.dart';
import 'package:null9/run_timer/run_timer.dart';
import 'package:null9/run_timer/saved_runs.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../pick_ban/shown.dart';
import '../voice_input/fake_watcher.dart';
import 'runs.dart';

void main() {
  late Settings settings;
  late OpenRun open;
  Hotkeys? hotkeys;

  setUp(() {
    hotkeys = null;
    settings = Settings(FakeSettingsStore());
    open = OpenRun(settings);
    addTearDown(open.dispose);
  });

  /// Opens it from a page, as the app does.
  Future<void> window(WidgetTester tester, {double textScale = 1}) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) =>
                RunSetup(open: open, settings: settings, hotkeys: hotkeys),
          ),
          child: const Text('page'),
        ),
      ),
      size: const Size(1280, 900),
      textScale: textScale,
    );
    await tester.tap(find.text('page'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Finder labelled(String label) => find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == label,
  );
  Finder tip(String words) =>
      find.byWidgetPredicate((one) => one is Tooltip && one.message == words);
  Finder splitField(int at) => find.descendant(
    of: labelled('Split $at'),
    matching: find.byType(TextField),
  );
  Finder nameField() => find.descendant(
    of: labelled('Name of the run'),
    matching: find.byType(TextField),
  );

  /// The names of the splits as they stand there.
  List<String> names(WidgetTester tester) => [
    for (final field in tester.widgetList<TextField>(find.byType(TextField)))
      field.controller!.text,
  ];

  bool canOpen(WidgetTester tester) =>
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Open the timer'),
          )
          .onPressed !=
      null;

  testWidgets('the first run needs only a name', (tester) async {
    await window(tester);
    expect(
      find.text(
        'Add a few splits, or none at all. Then it is a plain stopwatch.',
      ),
      findsOneWidget,
    );
    expect(canOpen(tester), isFalse);
    await tester.enterText(nameField(), ' Tea ');
    await tester.pump();
    await press(tester, 'Open the timer');
    expect(find.text('Run timer'), findsNothing);
    expect(open.timer!.run.name, 'Tea');
    expect(open.timer!.run.splits, isEmpty);
    expect(settings.runs.single, open.timer!.run);
  });

  testWidgets('Enter goes on to the next split, and empty ones are left out', (
    tester,
  ) async {
    await window(tester);
    await tester.enterText(nameField(), 'Lantern Road');
    await press(tester, 'Add a split');
    for (final name in ['The harbor', 'The bridge']) {
      // What was added has the focus.
      tester.testTextInput.enterText(name);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
    }
    expect(find.byType(TextField), findsNWidgets(4));
    await press(tester, 'Open the timer');
    expect(open.timer!.run.splits, ['The harbor', 'The bridge']);
  });

  testWidgets('a saved run comes back with its best times', (tester) async {
    settings.saveRun(lanternRoad());
    await window(tester);
    expect(find.text('Lantern Road, any order'), findsOneWidget);
    expect(nameField(), findsNothing);
    expect(names(tester).first, 'The harbor');
    expect(find.text('33:58.7'), findsOneWidget);
    await press(tester, 'Open the timer');
    expect(open.timer!.run, lanternRoad());
  });

  testWidgets('the run that was open last is chosen first', (tester) async {
    settings
      ..saveRun(Run(id: 'a', name: 'A'))
      ..saveRun(Run(id: 'z', name: 'Z'));
    await window(tester);
    await press(tester, 'A');
    await press(tester, 'Z');
    await press(tester, 'Open the timer');
    open.close();
    await window(tester);
    await press(tester, 'Open the timer');
    expect(open.timer!.run.id, 'z');
  });

  testWidgets('splits can be renamed, removed and moved', (tester) async {
    settings.saveRun(lanternRoad());
    await window(tester);
    await tester.enterText(splitField(1), 'The pier');
    await tester.tap(find.byTooltip('Remove The long bridge'));
    await tester.pumpAndSettle();
    expect(find.textContaining('best times are gone'), findsNothing);
    // With the keyboard, and by dragging.
    await tester.tap(splitField(1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(names(tester).take(3), ['The empty town', 'The pier', 'The ferry']);
    expect(find.textContaining('best times are gone'), findsOneWidget);
    final drag = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_indicator).last),
    );
    for (var n = 0; n < 6; n++) {
      await drag.moveBy(const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(names(tester), [
      'The empty town',
      'The pier',
      'The ferry',
      'The last lamp',
      'The hill',
    ]);
    await press(tester, 'Open the timer');
    expect(open.timer!.run.splits, [
      'The empty town',
      'The pier',
      'The ferry',
      'The last lamp',
      'The hill',
    ]);
    expect(open.timer!.run.bests, [
      null,
      ms(902000),
      ms(1300600),
      null,
      ms(2038700),
    ]);
    expect(settings.runs.single, open.timer!.run);
  });

  testWidgets('Cancel changes nothing', (tester) async {
    settings.saveRun(lanternRoad());
    await window(tester);
    await tester.enterText(splitField(1), 'The pier');
    await press(tester, 'Cancel');
    expect(settings.runs.single, lanternRoad());
    expect(open.timer, isNull);
  });

  testWidgets('a run can be renamed, and keeps its times', (tester) async {
    settings.saveRun(lanternRoad());
    await window(tester);
    await press(tester, 'Lantern Road, any order');
    await press(tester, 'Rename it');
    await tester.enterText(nameField(), 'Lantern Road');
    await tester.pump();
    await press(tester, 'Open the timer');
    expect(settings.runs.single.name, 'Lantern Road');
    expect(settings.runs.single.best, ms(2038700));
  });

  testWidgets('what was changed in two runs is saved for both', (tester) async {
    settings
      ..saveRun(lanternRoad())
      ..saveRun(Run(id: 'tea', name: 'Tea'));
    await window(tester);
    await tester.enterText(splitField(1), 'The pier');
    await press(tester, 'Lantern Road, any order');
    await press(tester, 'Tea');
    expect(find.byType(TextField), findsNothing);
    await press(tester, 'Open the timer');
    expect(open.timer!.run.id, 'tea');
    expect(settings.runs.first.splits.first, 'The pier');
  });

  testWidgets('a run is deleted only after a question', (tester) async {
    settings.saveRun(lanternRoad());
    open.open(lanternRoad());
    await window(tester);
    await press(tester, 'Lantern Road, any order');
    await press(tester, 'Delete it…');
    expect(find.text('Delete Lantern Road, any order?'), findsOneWidget);
    expect(
      find.text(
        "Its splits and your best time are only on this device, so they can't "
        'come back.',
      ),
      findsOneWidget,
    );
    await press(tester, 'Keep it');
    expect(settings.runs, hasLength(1));
    await press(tester, 'Lantern Road, any order');
    await press(tester, 'Delete it…');
    await press(tester, 'Delete');
    expect(settings.runs, isEmpty);
    // Or its timer would bring it back.
    expect(open.timer, isNull);
    expect(nameField(), findsOneWidget);
    // Nor does the window.
    await tester.enterText(nameField(), 'Tea');
    await tester.pump();
    await press(tester, 'Open the timer');
    expect(settings.runs.single.name, 'Tea');
  });

  testWidgets('after deleting one, the next shows what was changed of it', (
    tester,
  ) async {
    settings
      ..saveRun(Run(id: 'b', name: 'Harbor'))
      ..saveRun(Run(id: 'a', name: 'Lantern Road'))
      ..rememberRun('a');
    await window(tester);
    await press(tester, 'Add a split');
    await tester.enterText(splitField(1), 'Bridge');
    await tester.pump();
    await press(tester, 'Lantern Road');
    await press(tester, 'Harbor');
    await press(tester, 'Harbor');
    await press(tester, 'Delete it…');
    await press(tester, 'Delete');
    expect(names(tester), ['Bridge']);
    await press(tester, 'Open the timer');
    expect(open.timer!.run.splits, ['Bridge']);
  });

  testWidgets('a run that goes on is not thrown away', (tester) async {
    settings.saveRun(lanternRoad());
    open.open(lanternRoad());
    await window(tester);
    // As a hotkey does while the window is open.
    open.timer!.startOrSplit();
    await tester.pump();
    expect(canOpen(tester), isFalse);
    expect(
      find.text('Your run has started. Stop it before you change it.'),
      findsOneWidget,
    );
    await press(tester, 'Cancel');
    expect(open.timer!.phase, RunPhase.running);
  });

  testWidgets('no more splits than a run can have', (tester) async {
    settings.saveRun(
      Run(
        id: 'a',
        name: 'Long',
        splits: [for (var n = 0; n < Run.maxSplits; n++) 'Part $n'],
      ),
    );
    await window(tester);
    final add = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Add a split'),
        matching: find.bySubtype<OutlinedButton>(),
      ),
    );
    expect(add.onPressed, isNull);
  });

  testWidgets('hotkeys are set here, one after the other', (tester) async {
    final talk = FakeWatcher();
    final voice = voiceFor(FakeCallService(), watcher: talk);
    hotkeys = Hotkeys(
      voice: voice,
      watchers: KeyWatchers(
        talk: talk,
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
    );
    addTearDown(voice.dispose);
    addTearDown(hotkeys!.dispose);
    await window(tester);
    expect(find.text('Start, then split'), findsOneWidget);
    expect(
      find.text('They work without a call too, also while a game is in front.'),
      findsOneWidget,
    );
    await tester.tap(tip('Set a key for ${RunHotkey.split.title}'));
    await tester.pump();
    // Another one in the middle of it takes over.
    await tester.tap(tip('Set a key for ${RunHotkey.stop.title}'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await tester.pumpAndSettle();
    expect(hotkeys!.choices[RunHotkey.stop], const Hotkey(HoldKey.f8));
    expect(hotkeys!.choices[RunHotkey.split], isNull);
  });

  testWidgets('a phone has no hotkeys to set', (tester) async {
    await window(tester);
    expect(find.text('Hotkeys'), findsNothing);
  });

  testWidgets('says that it all stays here', (tester) async {
    await window(tester);
    expect(
      find.text(
        'Your runs, splits and best times stay on this device. Only you see '
        'the timer.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('large text fits', (tester) async {
    settings.saveRun(lanternRoad());
    await window(tester, textScale: 2);
    expect(tester.takeException(), isNull);
  });
}
