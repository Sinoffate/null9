import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/screens/closed_sign.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/sign_ground.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';
import 'package:null9/theme/sign_colours.dart';
import 'package:null9/theme/sign_shapes.dart';
import 'package:null9/theme/theme_file.dart';

import '../fake_settings_store.dart';
import '../interfaces/scene_app.dart';

const _orange = Color(0xFFFFB020);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Reading.loadFont();
    for (final interface in offeredInterfaces) {
      interface.loadFonts();
    }
  });

  Settings settingsWith(SignColours colours) => Settings(FakeSettingsStore())
    ..isTestVersion = true
    ..triesLater = true
    ..signColours = colours;

  test('The choice waits for its release', () {
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..signColours = SignColours.tealPink;
    expect(settings.signColours, SignColours.theme);
    settings.triesLater = true;
    expect(settings.signColours, SignColours.tealPink);
    settings.signColours = SignColours.theme;
    expect(settings.choicesWith('signs.'), isEmpty);
    settings.setChoice('signs.colours', 'purple');
    expect(settings.signColours, SignColours.theme);
  });

  test('No theme changes the choice or carries it', () {
    final settings = settingsWith(SignColours.blueOrange);
    for (final look in Look.readyMade) {
      settings.look = look;
      expect(settings.signColours, SignColours.blueOrange);
    }
    settings.look = Look.standard;
    final shared = writeTheme(settings.look);
    settings.signColours = SignColours.tealPink;
    expect(writeTheme(settings.look), shared);
  });

  Future<void> open(WidgetTester tester, Settings settings) async {
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: settings,
        builder: (_, _) => SignShapes(
          hasSecond: settings.triesLater,
          colours: settings.signColours,
          child: MaterialApp(
            theme: Palette.of(settings.look)
                .withSigns(settings.signColours)
                .theme,
            home: Scaffold(body: LookPage(settings: settings)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('A press picks a set, and says which one it is', (tester) async {
    final handle = tester.ensureSemantics();
    final settings = settingsWith(SignColours.theme);
    await open(tester, settings);
    final set = find.bySemanticsLabel(
      'Blue and orange. If you mix up red and green',
    );
    await tester.scrollUntilVisible(
      set,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(set);
    await tester.pumpAndSettle();
    expect(settings.signColours, SignColours.blueOrange);
    expect(
      tester.getSemantics(set),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    handle.dispose();
  });

  testWidgets('The choice is not there before its release', (tester) async {
    await open(tester, Settings(FakeSettingsStore()));
    expect(find.text('Colors of signs'), findsNothing);
  });

  const muted = {
    'ben': {'muted': true},
  };

  Iterable<Color> taken(WidgetTester tester) =>
      tester.widgetList<TakenIcon>(find.byType(TakenIcon)).map((i) => i.colour);

  Future<SceneApp> start(
    WidgetTester tester,
    String interface, {
    String look = 'Null9 dark',
  }) async {
    final it = SceneApp(interface)
      ..settings.isTestVersion = true
      ..settings.triesLater = true
      ..settings.look = Look.readyMade.singleWhere((one) => one.name == look)
      ..settings.signColours = SignColours.blueOrange;
    await it.open(tester);
    await it.joinWorkshop(tester, muted);
    return it;
  }

  // An interface keeps its own colours, but not those of its signs.
  for (final interface in ['', 'edge_bar', 'campfire', 'radio', 'dive']) {
    testWidgets('Signs follow the choice in "$interface"', (tester) async {
      final it = await start(tester, interface);
      final picked = taken(tester).toSet();
      expect(picked, isNotEmpty);
      // The list of the dive is less dark, so the same orange is a little lighter there.
      if (interface != 'dive') expect(picked, {_orange});
      it.settings.signColours = SignColours.theme;
      await tester.pumpAndSettle();
      expect(taken(tester).toSet().intersection(picked), isEmpty);
    });
  }

  testWidgets('They stand on a dark ground where the list is in between', (
    tester,
  ) async {
    final it = await start(tester, '', look: 'Nostalgia');
    final sign = find.descendant(
      of: find.byType(SignGround),
      matching: find.byType(TakenIcon),
    );
    expect(sign, findsOne);
    expect(tester.widget<TakenIcon>(sign).colour, _orange);
    final ground = find.descendant(
      of: find.byType(SignGround),
      matching: find.byWidgetPredicate(
        (one) =>
            one is DecoratedBox &&
            one.decoration is BoxDecoration &&
            (one.decoration as BoxDecoration).color == const Color(0xFF10191B),
      ),
    );
    expect(ground, findsWidgets);
    it.settings.look = Look.standard;
    await tester.pumpAndSettle();
    expect(ground, findsNothing);
  });
}
