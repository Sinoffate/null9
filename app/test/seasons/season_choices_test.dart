import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/look_preview.dart';
import 'package:null9/seasons/season.dart';
import 'package:null9/seasons/season_art.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart';

void main() {
  late Settings settings;
  // Otherwise it arrives in the middle of a test.
  setUpAll(Reading.loadFont);
  setUp(
    () => settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true,
  );

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: settings,
        builder: (_, _) => MaterialApp(
          theme: Palette.of(settings.look).theme,
          home: Scaffold(body: LookPage(settings: settings)),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('Fireworks'),
      200,
      // With large text, the page is long.
      maxScrolls: 200,
      scrollable: find
          .descendant(
            of: find.byType(LookPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Finder turn(String name) => find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
    matching: find.byType(Switch),
  );

  Future<void> pick(WidgetTester tester, String label, String value) async {
    await tester.tap(find.widgetWithText(DropdownButtonFormField<int>, label));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(value).last,
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }

  testWidgets('chooses a season and its days', (tester) async {
    await open(tester);
    expect(find.text('Day, month'), findsNothing);
    await tapOn(tester, turn('Petals'));
    expect(find.text('Day, month'), findsNWidgets(2));
    expect(find.text('Choose the first and the last day.'), findsOneWidget);

    await tapOn(tester, find.text('Day, month').first);
    expect(find.text('First day of petals'), findsOneWidget);
    expect(isEnabled(tester, 'Choose'), isFalse);
    await pick(tester, 'Month', 'April');
    await pick(tester, 'Day', '3');
    await tapOn(tester, find.text('Choose'));
    expect(settings.firstDayOf(Season.petals)!.code, '04-03');
    expect(find.text('3 April'), findsOneWidget);
    expect(settings.daysOf(Season.petals), isNull);
  });

  testWidgets('says which of two shows', (tester) async {
    for (final (season, from, to) in [
      (Season.snow, '12-01', '02-28'),
      (Season.fireworks, '12-31', '01-01'),
    ]) {
      settings
        ..setSeason(season, isOn: true)
        ..setFirstDayOf(season, YearDay.read(from)!)
        ..setLastDayOf(season, YearDay.read(to)!);
    }
    await open(tester);
    await findOnLook(
      tester,
      find.text('On 31 December and 1 January you see the fireworks.'),
    );
  });

  testWidgets('shows one in the preview for ten seconds', (tester) async {
    await open(tester);
    SeasonLayer layer() => tester.widget(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is LookPreview && !w.isSmall),
        matching: find.byType(SeasonLayer),
      ),
    );
    expect(layer().season, isNull);
    await tester.ensureVisible(find.text('Try it').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try it').first);
    await tester.pump();
    expect(layer().season, Season.snow);
    await tester.pump(const Duration(seconds: 9));
    expect(layer().season, Season.snow);
    await tester.pump(const Duration(seconds: 1));
    expect(layer().season, isNull);
  });

  testWidgets('says why nothing moves', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    expect(find.text('Try it'), findsNothing);
    await findOnLook(tester, find.text('Off at the moment'));
  });

  testWidgets('says that other interfaces have none', (tester) async {
    final other = offeredInterfaces(settings).first;
    settings.interface = other.id;
    await open(tester);
    await findOnLook(tester, find.text('Not in ${other.name}'));
  });

  testWidgets('fits on a small phone with large text', (tester) async {
    settings.setSeason(Season.fireworks, isOn: true);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(360, 640));
    expect(find.text('Try it'), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('It rests by itself'), findsOneWidget);
  });

  testWidgets('is not there before its release', (tester) async {
    settings.triesLater = false;
    tester.view
      ..physicalSize = const Size(1440, 6000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(settings.look).theme,
        home: Scaffold(body: LookPage(settings: settings)),
      ),
    );
    expect(find.text('Backdrop'), findsOneWidget);
    expect(find.text('Seasons'), findsNothing);
  });

  testDesktop('falls behind the messages of the open channel only', (
    tester,
  ) async {
    final app = OpenApp()..now = () => DateTime(2027, 1, 2, 12);
    app.settings
      ..isTestVersion = true
      ..triesLater = true
      ..setSeason(Season.snow, isOn: true)
      ..setFirstDayOf(Season.snow, YearDay.read('12-01')!)
      ..setLastDayOf(Season.snow, YearDay.read('02-28')!);
    await app.open(tester);
    final art = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is SeasonPainter,
    );
    await tapOn(tester, find.text('netcode').first);
    expect(art, findsNothing, reason: 'the test asks for less motion');
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
    expect(art, findsOneWidget);
    final box = tester.getRect(art);
    final write = tester.getRect(find.byType(TextField).last);
    expect(box.bottom, lessThanOrEqualTo(write.top));
    expect(box.left, greaterThan(200));
    expect(box.top, greaterThan(60));
    debugDefaultTargetPlatformOverride = null;
  });
}
