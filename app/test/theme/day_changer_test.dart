import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/day_changer.dart';
import 'package:null9/theme/half_of_day.dart';

import '../fake_settings_store.dart';

void main() {
  late Settings settings;
  late DayChanger changer;

  /// Starts at [clock], a few seconds before the night at 20:00 unless told otherwise. The
  /// clock goes on with the time of the test.
  Future<void> open(
    WidgetTester tester, {
    DateTime? clock,
    bool withSystem = false,
    Future<bool> Function()? systemSays,
    Widget? body,
  }) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true
      ..dayFollowsSystem = withSystem
      ..followsDay = true;
    final before = tester.binding.clock.now();
    final start = clock ?? DateTime(2026, 12, 30, 19, 59, 55);
    changer = DayChanger(
      settings,
      now: () => start.add(tester.binding.clock.now().difference(before)),
      systemSays: systemSays ?? () async => true,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
    changer.start();
    addTearDown(changer.dispose);
    await tester.pump();
  }

  /// Ends the timers, which a test must not leave behind.
  void end() => changer.dispose();

  testWidgets('changes at the times of the person', (tester) async {
    await open(tester);
    expect(settings.half, HalfOfDay.day);
    expect(settings.shownLook.name, 'Daylight');
    await tester.pump(const Duration(seconds: 4));
    expect(settings.half, HalfOfDay.day);
    await tester.pump(const Duration(seconds: 1));
    expect(settings.half, HalfOfDay.night);
    expect(settings.shownLook.name, 'Null9 dark');

    settings.setDayTimes(day: 20 * 60 + 2, night: 60);
    await tester.pump(const Duration(seconds: 119));
    expect(settings.half, HalfOfDay.night);
    await tester.pump(const Duration(seconds: 1));
    expect(settings.half, HalfOfDay.day);
    end();
  });

  testWidgets('starts with the right one', (tester) async {
    await open(tester, clock: DateTime(2026, 12, 30, 3));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('changes with the system', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await open(tester, clock: DateTime(2026, 12, 30, 12), withSystem: true);
    expect(settings.half, HalfOfDay.night);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    expect(settings.half, HalfOfDay.day);
    // The times do not count.
    await tester.pump(const Duration(hours: 12));
    expect(settings.half, HalfOfDay.day);
    end();
  });

  testWidgets('uses the times if the system does not say it', (tester) async {
    final answer = Completer<bool>();
    await open(
      tester,
      clock: DateTime(2026, 12, 30, 21),
      withSystem: true,
      systemSays: () => answer.future,
    );
    expect(settings.half, HalfOfDay.day);
    answer.complete(false);
    await tester.pump();
    expect(settings.half, HalfOfDay.night);
    await tester.pump(const Duration(hours: 11));
    expect(settings.half, HalfOfDay.day);
    end();
  });

  testWidgets('asks again when the app is back, if there was no answer', (
    tester,
  ) async {
    var says = false;
    await open(
      tester,
      clock: DateTime(2026, 12, 30, 21),
      withSystem: true,
      systemSays: () async => says,
    );
    expect(settings.half, HalfOfDay.night);
    says = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(settings.half, HalfOfDay.day);
    end();
  });

  testWidgets('looks less often behind a window that stays open', (
    tester,
  ) async {
    await open(tester);
    final finger = await tester.startGesture(const Offset(100, 100));
    await tester.pump(const Duration(minutes: 5));
    await finger.up();
    await tester.pump(const Duration(seconds: 10));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('asks the system only once, and only if it counts', (
    tester,
  ) async {
    var questions = 0;
    await open(
      tester,
      systemSays: () async {
        questions++;
        return true;
      },
    );
    expect(questions, 0);
    settings.dayFollowsSystem = true;
    await tester.pump();
    settings.showsRoleColours = false;
    await tester.pump();
    expect(questions, 1);
    end();
  });

  testWidgets('waits until 3 seconds after the last letter', (tester) async {
    await open(tester, body: const TextField());
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(seconds: 4));
    // As a phone does it, without any key.
    await tester.enterText(find.byType(TextField), 'I think the cave');
    await tester.pump(const Duration(seconds: 2));
    expect(settings.half, HalfOfDay.day);
    await tester.enterText(find.byType(TextField), 'I think the cave is');
    await tester.pump(const Duration(milliseconds: 2900));
    expect(settings.half, HalfOfDay.day);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('also waits after a key outside a text', (tester) async {
    await open(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(settings.half, HalfOfDay.day);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('waits for a text that took the place of another', (
    tester,
  ) async {
    final (first, second) = (TextEditingController(), TextEditingController());
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    Widget field(TextEditingController text) => MaterialApp(
      home: Scaffold(
        body: TextField(controller: text, focusNode: focus),
      ),
    );
    await open(tester);
    await tester.pumpWidget(field(first));
    focus.requestFocus();
    await tester.pump();
    await tester.pumpWidget(field(second));
    second.text = 'typed without a key';
    await tester.pump(const Duration(seconds: 5));
    expect(settings.half, HalfOfDay.day);
    await tester.pump(const Duration(seconds: 4));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('waits while something is dragged', (tester) async {
    await open(tester);
    final finger = await tester.startGesture(const Offset(100, 100));
    await finger.moveBy(const Offset(50, 0));
    await tester.pump(const Duration(seconds: 30));
    expect(settings.half, HalfOfDay.day);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('waits for a menu', (tester) async {
    final menu = MenuController();
    await open(
      tester,
      body: MenuAnchor(
        controller: menu,
        menuChildren: [
          MenuItemButton(onPressed: () {}, child: const Text('Reply')),
        ],
        child: const Text('Message'),
      ),
    );
    menu.open();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Reply'), findsOneWidget);
    expect(settings.half, HalfOfDay.day);
    menu.close();
    await tester.pump(const Duration(seconds: 1));
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('waits for a window, but not for a page', (tester) async {
    await open(tester);
    final app = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      app.push(MaterialPageRoute<void>(builder: (_) => const Text('A page'))),
    );
    await tester.pump(const Duration(seconds: 1));
    unawaited(
      showDialog<void>(
        context: app.context,
        builder: (_) => const AlertDialog(title: Text('Leave?')),
      ),
    );
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Leave?'), findsOneWidget);
    expect(settings.half, HalfOfDay.day);
    app.pop();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('A page'), findsOneWidget);
    expect(settings.half, HalfOfDay.night);
    end();
  });

  testWidgets('does nothing while there is one theme', (tester) async {
    await open(tester);
    settings.followsDay = false;
    await tester.pump(const Duration(minutes: 5));
    expect(settings.half, HalfOfDay.day);
    // It is right again at once when that changes, also while someone types.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    settings.followsDay = true;
    expect(settings.half, HalfOfDay.night);
    settings.triesLater = false;
    // The test would fail for a timer that is left.
  });
}
