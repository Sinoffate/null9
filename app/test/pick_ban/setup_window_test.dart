import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/saved_lists/saved_lists.dart';
import 'package:null9/pick_ban/setup_window.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import 'games.dart';
import 'shown.dart';

void main() {
  late Settings settings;
  late ValueNotifier<List<String>> here;
  late List<Map<String, Object?>> started;
  late String? refusal;
  bool? answer;

  setUp(() {
    settings = Settings(FakeSettingsStore());
    here = ValueNotifier(['mako', 'tess', 'vee', 'ann', 'orrin', 'dax']);
    started = [];
    refusal = null;
    answer = null;
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = wide,
    double textScale = 1,
    TeamsFrom? fromMatch,
  }) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answer = await setUpPickBan(
            context,
            people: (changes: here, here: () => here.value, nameOf: nameOf),
            settings: settings,
            fromMatch: fromMatch,
            random: Random(1),
            start: (plan) async {
              started.add(plan.toJson());
              return refusal;
            },
          ),
          child: const Text('Open'),
        ),
      ),
      size: size,
      textScale: textScale,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  final names7 = find.byType(TextField);
  Future<void> type(WidgetTester tester, [List<String> what = names]) async {
    await tester.enterText(names7, what.join('\n'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  final toss = find.widgetWithText(FilledButton, 'Toss the coin');
  bool canToss(WidgetTester tester) =>
      tester.widget<FilledButton>(toss).onPressed != null;

  Set<Object?> team(Map<String, Object?> plan, int at) => {
    ...((plan['teams']! as List)[at] as Map)['people'] as List,
  };

  testWidgets('starts with names, teams and the order for three maps', (
    tester,
  ) async {
    await open(tester);
    expect(canToss(tester), isFalse);
    await type(tester);
    expect(find.text('7 of 200'), findsOneWidget);
    expect(
      find.text('Ban, ban, pick, pick, ban, ban, and the last one.'),
      findsOneWidget,
    );
    await tap(tester, toss);
    final plan = started.single;
    expect(plan['names'], names);
    expect(plan['has_last'], isTrue);
    expect(plan['step_seconds'], 30);
    expect(plan['order'], hasLength(6));
    expect({...team(plan, 0), ...team(plan, 1)}, {...here.value});
    expect(answer, isTrue);
  });

  testWidgets('says what is missing, and follows the number of maps', (
    tester,
  ) async {
    await open(tester);
    await type(tester, names.sublist(0, 5));
    expect(
      find.text('3 maps with this order need 7 names. There are 5.'),
      findsOneWidget,
    );
    expect(canToss(tester), isFalse);
    await tap(tester, find.text('1 map'));
    expect(find.text('4 bans in turn, and the last one.'), findsOneWidget);
    expect(canToss(tester), isTrue);
  });

  testWidgets('stays open and says why, when the server refuses', (
    tester,
  ) async {
    refusal = 'Someone in the teams has left the call.';
    await open(tester);
    await type(tester);
    await tap(tester, toss);
    expect(find.text(refusal!), findsOneWidget);
    expect(answer, isNull);
    expect(canToss(tester), isTrue);
  });

  testWidgets('offers the names of last time again', (tester) async {
    await open(tester);
    await type(tester);
    await tap(tester, toss);
    await open(tester);
    expect(find.text('7 of 200'), findsOneWidget);
    expect(find.text('Last list'), findsOneWidget);
    expect(canToss(tester), isTrue);
  });

  testWidgets('keeps lists with a title, and deletes them', (tester) async {
    await open(tester);
    await type(tester);
    await tap(tester, find.text('New list'));
    await tap(tester, find.text('Save with a title…'));
    await tester.enterText(find.byType(TextField).last, 'Our seven maps');
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    expect(SavedLists(settings, 'pick_ban').all.single.title, 'Our seven maps');

    await tap(tester, find.text('Our seven maps'));
    await tap(tester, find.text('New list'));
    expect(find.text('0 of 200'), findsOneWidget);
    await tap(tester, find.text('New list'));
    await tap(tester, find.text('Our seven maps'));
    expect(find.text('7 of 200'), findsOneWidget);

    await tap(tester, find.text('Our seven maps'));
    await tap(tester, find.text('Delete “Our seven maps”'));
    expect(SavedLists(settings, 'pick_ban').all, isEmpty);
    expect(find.text('7 of 200'), findsOneWidget);
  });

  testWidgets('moves people, and changes who decides', (tester) async {
    await open(
      tester,
      fromMatch: (_) async => (['mako', 'tess', 'gone'], ['ann', 'orrin']),
    );
    await type(tester);
    await tap(tester, find.text('From a tournament match'));
    expect(find.text('Only watching'), findsOneWidget);
    await tap(tester, find.text('Dax'));
    await tap(tester, find.text('Move to Team 2'));
    await tap(tester, find.text('Change').last);
    await tap(tester, find.text('Orrin decides'));
    expect(find.text('Orrin decides.'), findsOneWidget);
    await tap(tester, toss);
    expect(started.single['teams'], [
      {
        'people': ['mako', 'tess'],
        'decides': 'mako',
      },
      {
        'people': ['ann', 'orrin', 'dax'],
        'decides': 'orrin',
      },
    ]);
  });

  testWidgets('takes out whoever leaves the call meanwhile', (tester) async {
    await open(tester);
    await type(tester);
    here.value = ['mako', 'tess'];
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsNothing);
    here.value = ['mako'];
    await tester.pumpAndSettle();
    expect(find.text('Nobody is in this team.'), findsAtLeast(1));
    expect(canToss(tester), isFalse);
  });

  testWidgets('the order can be changed step by step', (tester) async {
    await open(tester);
    await type(tester, names.sublist(0, 5));
    await tap(tester, find.text('Change the order'));
    await tap(tester, find.byTooltip('Leave out step 1'));
    await tap(tester, find.byTooltip('Leave out step 1'));
    expect(find.text('The team that begins'), findsNWidgets(2));
    await tap(tester, find.text('Use this order'));
    expect(
      find.text('Pick, pick, ban, ban, and the last one.'),
      findsOneWidget,
    );
    expect(canToss(tester), isTrue);
    // The ready one is a press away.
    await tap(tester, find.text('3 maps'));
    expect(canToss(tester), isFalse);
  });

  testWidgets('steps move with the keyboard, and can be added', (tester) async {
    await open(tester);
    await type(tester);
    await tap(tester, find.text('Change the order'));
    await tap(tester, find.byTooltip('Make it a ban').first);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.alt);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.alt);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Add a step'));
    await tap(tester, find.text('Use this order'));
    expect(
      find.text('Ban, ban, pick, 4 bans, and the last one.'),
      findsOneWidget,
    );
  });

  testWidgets('a list is saved even if the window got narrower meanwhile', (
    tester,
  ) async {
    await open(tester);
    await type(tester);
    await tap(tester, find.text('New list'));
    await tap(tester, find.text('Save with a title…'));
    tester.view.physicalSize = narrow;
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Ours');
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    expect(SavedLists(settings, 'pick_ban').all.single.title, 'Ours');
    expect(find.text('Ours'), findsOneWidget);
  });

  for (final (name, size, scale) in [
    ('a phone', narrow, 1.0),
    ('a phone with large text', narrow, 2.0),
    ('a small window', const Size(900, 560), 1.3),
  ]) {
    testWidgets('fits on $name', (tester) async {
      await open(tester, size: size, textScale: scale);
      await type(tester);
      await tap(tester, find.text('Change the order'));
      await tap(tester, find.text('Cancel').last);
      await tap(tester, toss);
      expect(started, hasLength(1));
    });
  }
}
