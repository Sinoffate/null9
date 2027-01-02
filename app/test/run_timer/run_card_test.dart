import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/run_timer/open_run.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/run_card.dart';
import 'package:null9/run_timer/run_clock.dart';
import 'package:null9/run_timer/run_timer.dart';
import 'package:null9/run_timer/saved_runs.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import '../pick_ban/shown.dart';
import 'runs.dart';

void main() {
  late Duration now;
  late Settings settings;
  late OpenRun open;
  late List<String> asked;

  setUp(() {
    now = Duration.zero;
    asked = [];
    settings = Settings(FakeSettingsStore());
    open = OpenRun(settings, now: () => now)..open(lanternRoad());
    addTearDown(open.dispose);
  });

  Future<void> card(
    WidgetTester tester, {
    Size size = wide,
    bool isPhone = false,
    double textScale = 1,
    int rows = 6,
  }) => show(
    tester,
    SingleChildScrollView(
      child: RunCard(
        open: open,
        isPhone: isPhone,
        rows: rows,
        onChange: () => asked.add('change'),
        onPost: () => asked.add('post'),
        onWindow: isPhone ? null : () => asked.add('window'),
      ),
    ),
    size: size,
    textScale: textScale,
  );

  Future<void> press(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  /// Goes through the splits at [times].
  Future<void> run(WidgetTester tester, List<int> times) async {
    await press(tester, 'Start');
    for (final time in times) {
      now = ms(time);
      await press(tester, 'Split');
    }
  }

  String bigTime(WidgetTester tester) => tester
      .widget<RunTime>(find.byType(RunTime))
      .time
      .inMilliseconds
      .toString();

  Future<void> menu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More for the run timer'));
    await tester.pumpAndSettle();
  }

  testWidgets('before the start it shows the best times', (tester) async {
    await card(tester);
    expect(find.text('Lantern Road, any order'), findsOneWidget);
    expect(find.text('You run'), findsOneWidget);
    expect(find.text('4:15.4'), findsOneWidget);
    expect(find.text('Best 33:58.7'), findsOneWidget);
    expect(find.text('Split'), findsNothing);
    await press(tester, 'Change…');
    expect(asked, ['change']);
  });

  testWidgets('splits show how far ahead or behind the runner is', (
    tester,
  ) async {
    await card(tester);
    await run(tester, goodTry.take(2).toList());
    expect(find.text('4:12.3'), findsOneWidget);
    expect(find.text('−3.1'), findsOneWidget);
    // In the list, and beside the time.
    expect(find.text('+1.4'), findsNWidgets(2));
    expect(find.text('Last split'), findsOneWidget);
    await press(tester, 'Undo split');
    expect(find.text('+1.4'), findsNothing);
    expect(open.timer!.current, 1);
  });

  testWidgets('the time goes on by itself, and rests after the end', (
    tester,
  ) async {
    await card(tester);
    await press(tester, 'Start');
    now = ms(751420);
    await tester.pump(const Duration(milliseconds: 150));
    expect(bigTime(tester), '751420');
    await press(tester, 'Stop');
    now = ms(800000);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Stopped at 12:31.4'), findsOneWidget);
  });

  testWidgets('a new best time can be posted and run again', (tester) async {
    await card(tester);
    await run(tester, goodTry);
    expect(find.text('You ran'), findsOneWidget);
    expect(find.text('New best'), findsOneWidget);
    expect(find.text('−16.8'), findsNWidgets(2));
    expect(settings.runs.single.best, ms(2021900));
    await press(tester, 'Post in a channel…');
    expect(asked, ['post']);
    await press(tester, 'Again');
    expect(open.timer!.phase, RunPhase.ready);
    expect(find.text('Best 33:41.9'), findsOneWidget);
  });

  testWidgets('a slower run says how far it was behind', (tester) async {
    await card(tester);
    await run(tester, [260000, 600000, 910000, 1310000, 1640000, 2040700]);
    expect(find.text('New best'), findsNothing);
    expect(find.text('Behind your best'), findsOneWidget);
    expect(find.text('+2.0'), findsNWidgets(2));
    await press(tester, 'Close');
    expect(open.timer, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a run that stops early can keep its best splits', (
    tester,
  ) async {
    await card(tester);
    await run(tester, goodTry.take(2).toList());
    now = ms(751400);
    await press(tester, 'Stop');
    expect(find.text('Stopped at 12:31.4'), findsOneWidget);
    expect(
      find.text('2 of 6 splits. The harbor was your best so far.'),
      findsOneWidget,
    );
    expect(settings.runs, isEmpty);
    await press(tester, 'Keep the best split');
    expect(settings.runs.single.bests.first, ms(252300));
    expect(find.text('Keep the best split'), findsNothing);
    expect(find.text('Throw it away'), findsNothing);
    await press(tester, 'Again');
    expect(find.text('4:12.3'), findsOneWidget);
  });

  testWidgets('a run that stops early can be thrown away', (tester) async {
    await card(tester);
    await run(tester, goodTry.take(1).toList());
    await press(tester, 'Stop');
    await press(tester, 'Throw it away');
    expect(open.timer, isNull);
    expect(settings.runs, isEmpty);
  });

  testWidgets('without a better split there is nothing to keep', (
    tester,
  ) async {
    await card(tester);
    await run(tester, [260000]);
    await press(tester, 'Stop');
    expect(find.text('1 of 6 splits.'), findsOneWidget);
    expect(find.textContaining('Keep the best'), findsNothing);
    await press(tester, 'Close');
    expect(open.timer, isNull);
  });

  testWidgets('a stop by mistake can be taken back', (tester) async {
    await card(tester);
    await press(tester, 'Start');
    await press(tester, 'Stop');
    now = ms(5000);
    await press(tester, 'Go on');
    expect(open.timer!.phase, RunPhase.running);
    expect(open.timer!.elapsed, ms(5000));
  });

  testWidgets('a run without splits is a plain stopwatch', (tester) async {
    open.open(Run(id: 'tea', name: 'Tea'));
    await card(tester);
    expect(find.text('No time yet'), findsOneWidget);
    await press(tester, 'Start');
    expect(find.text('Split'), findsNothing);
    expect(find.text('Undo split'), findsNothing);
    now = ms(60000);
    await press(tester, 'Stop');
    expect(find.text('New best'), findsOneWidget);
    expect(settings.runs.single.best, ms(60000));
  });

  testWidgets('the menu opens the window for OBS and changes the run', (
    tester,
  ) async {
    await card(tester);
    await menu(tester);
    await press(tester, 'Open a window for OBS');
    await menu(tester);
    await press(tester, 'Change the run…');
    expect(asked, ['window', 'change']);
    await menu(tester);
    await press(tester, 'Close the timer');
    expect(open.timer, isNull);
  });

  testWidgets('closing asks first while the run goes on', (tester) async {
    await card(tester);
    await press(tester, 'Start');
    await menu(tester);
    // That would throw the run away.
    expect(find.text('Change the run…'), findsNothing);
    await press(tester, 'Close the timer');
    expect(find.text('Close the timer?'), findsOneWidget);
    await press(tester, 'Keep it open');
    expect(open.timer, isNotNull);
    await menu(tester);
    await press(tester, 'Close the timer');
    await press(tester, 'Close it');
    expect(open.timer, isNull);
  });

  testWidgets('a screen reader hears each split once, and never the time', (
    tester,
  ) async {
    final said = listen(tester);
    await card(tester);
    await run(tester, goodTry.take(2).toList());
    expect(said, [
      'Started',
      'The harbor, 4 minutes 12.3, 3.1 seconds ahead',
      'The long bridge, 9 minutes 48, 1.4 seconds behind',
    ]);
    now = ms(751400);
    await tester.pump(const Duration(seconds: 1));
    expect(said, hasLength(3));
    expect(find.bySemanticsLabel('12 minutes 31.4'), findsOneWidget);
    expect(
      find.bySemanticsLabel('The ferry, best 21 minutes 40.6'),
      findsOneWidget,
    );
    await press(tester, 'Undo split');
    await press(tester, 'Stop');
    expect(said.skip(3), [
      'The long bridge is taken back',
      'Stopped at 12 minutes 31.4',
    ]);
  });

  testWidgets('a screen reader hears the end', (tester) async {
    final said = listen(tester);
    await card(tester);
    await run(tester, goodTry);
    expect(
      said.last,
      'The last lamp, 33 minutes 41.9, 16.8 seconds ahead. New best',
    );
  });

  testWidgets('a run that is done shows from its first split', (tester) async {
    open.timer!.startOrSplit();
    for (final time in goodTry) {
      now = ms(time);
      open.timer!.startOrSplit();
    }
    await card(tester);
    await tester.pump();
    expect(
      tester.getTopLeft(find.text('The harbor')).dy,
      greaterThan(tester.getBottomLeft(find.text('You ran')).dy),
    );
  });

  testWidgets('a long run keeps the split that the runner is in on screen', (
    tester,
  ) async {
    open.open(
      Run(
        id: 'long',
        name: 'Long',
        splits: [for (var n = 1; n <= 50; n++) 'Part $n'],
      ),
    );
    await card(tester);
    expect(find.text('Part 1').hitTestable(), findsOneWidget);
    await run(tester, [for (var n = 1; n <= 30; n++) n * 1000]);
    expect(find.text('Part 31').hitTestable(), findsOneWidget);
    expect(find.text('Part 30').hitTestable(), findsOneWidget);
    expect(find.text('Split').hitTestable(), findsOneWidget);
  });

  testWidgets('on a phone "Split" is large and there is no window for OBS', (
    tester,
  ) async {
    await card(tester, size: narrow, isPhone: true);
    await press(tester, 'Start');
    final split = tester.getSize(find.widgetWithText(FilledButton, 'Split'));
    expect(split.height, 72);
    expect(split.width, greaterThan(300));
    await menu(tester);
    expect(find.text('Open a window for OBS'), findsNothing);
  });

  for (final (name, size, isPhone) in [
    ('a phone', narrow, true),
    ('a desktop', wide, false),
  ]) {
    testWidgets('large text fits on $name in every state', (tester) async {
      await card(tester, size: size, isPhone: isPhone, textScale: 2);
      await run(tester, goodTry.take(2).toList());
      await tester.ensureVisible(find.text('Stop'));
      await press(tester, 'Stop');
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Go on'));
      await press(tester, 'Go on');
      for (final time in goodTry.skip(2)) {
        now = ms(time);
        await tester.ensureVisible(find.text('Split'));
        await press(tester, 'Split');
      }
      expect(find.text('New best'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('it costs nothing while the time stands still', (tester) async {
    await card(tester);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    // A timer that is still waiting would fail this test at its end.
    await press(tester, 'Start');
    await press(tester, 'Stop');
    await tester.pumpWidget(const SizedBox());
  });
}
