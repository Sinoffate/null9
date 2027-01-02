import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/theme_files.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/half_of_day.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';
import 'package:null9/theme/theme_file.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart' show findOnLook;

class _FakeFiles implements ThemeFiles {
  List<int>? picked;
  ThemeFileException? failure;
  (String, String)? saved;

  @override
  bool canSave = true;

  @override
  Future<List<int>?> open() async {
    if (failure case final failure?) throw failure;
    return picked;
  }

  @override
  Future<bool> save(String name, String text) async {
    if (failure case final failure?) throw failure;
    saved = (name, text);
    return true;
  }
}

class _FakePicker implements FilePicker {
  /// Of the file that the person picks.
  String? path;

  @override
  Future<List<PickedFile>> pick() async => [
    if (path case final path?) await fileAt(path),
  ];
}

void main() {
  // The page "Look" shows it, and it must not arrive in the middle of a test.
  setUpAll(Reading.loadFont);

  late Settings settings;
  late FakeSettingsStore store;
  late _FakeFiles files;
  late _FakePicker picker;
  final ember = Look.readyMade[2];

  // The page shows a sample of it.
  setUpAll(Reading.loadFont);

  setUp(() {
    store = FakeSettingsStore();
    settings = Settings(store);
    files = _FakeFiles();
    picker = _FakePicker();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: settings,
        builder: (_, _) => MaterialApp(
          theme: Palette.of(settings.look).theme,
          home: Scaffold(
            body: LookPage(settings: settings, files: files, picker: picker),
          ),
        ),
      ),
    );
  }

  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    if (find.byType(LookPage).evaluate().isNotEmpty &&
        find.byType(Dialog).evaluate().isEmpty) {
      await findOnLook(tester, finder);
    }
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('starts from a ready-made theme and saves a new one', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('Ember'));
    await tapOn(tester, find.text('Right'));
    await tapOn(tester, find.text('Compact'));
    await tapOn(tester, find.text('Square'));
    await tapOn(tester, find.text('Large'));
    final mine = ember.copyWith(
      name: 'Lava',
      side: ListSide.right,
      spacing: Spacing.compact,
      corners: Corners.square,
      textSize: TextSize.large,
    );
    expect(settings.look, mine.copyWith(name: 'My theme'));
    await tapOn(tester, find.text('Save theme'));
    await tester.enterText(find.byType(TextField), 'Ember');
    await tapOn(tester, find.text('Save'));
    expect(find.textContaining('ready-made theme has that'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' Lava ');
    await tapOn(tester, find.text('Save'));
    expect(settings.themes, [mine]);
    expect(settings.look, mine);
    expect(find.text('Lava'), findsOneWidget);
  });

  group('a theme for the day and one for the night', () {
    final place = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label ?? '').startsWith(RegExp('Day, |Night, ')),
    );
    List<String> places() => [
      for (final one in place.evaluate())
        (one.widget as Semantics).properties.label!,
    ];
    Finder placeOf(String half) => find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label ?? '').startsWith('$half, '),
    );
    const turnOn = 'One theme for the day, one for the night';
    setUp(
      () => settings
        ..isTestVersion = true
        ..triesLater = true
        ..half = HalfOfDay.night,
    );

    testWidgets('are only offered with the switch for what comes later', (
      tester,
    ) async {
      settings.triesLater = false;
      await open(tester);
      expect(find.text(turnOn), findsNothing);
      settings.triesLater = true;
      await tester.pump();
      expect(find.text(turnOn), findsOne);
      expect(place, findsNothing);
    });

    testWidgets('are changed one at a time', (tester) async {
      await open(tester);
      await tapOn(tester, find.text(turnOn));
      expect(places(), [
        'Day, Daylight. When the phone is light',
        'Night, Null9 dark. Now',
      ]);
      expect(find.text('How the day looks'), findsOne);
      await tapOn(tester, find.text('Nostalgia'));
      expect(settings.themeFor(HalfOfDay.day).name, 'Nostalgia');
      expect(settings.shownLook, Look.standard);

      await tapOn(tester, placeOf('Night'));
      expect(find.text('Choose for the night'), findsOne);
      expect(find.text('How the night looks'), findsOne);
      await tapOn(tester, find.text('Ember'));
      expect(settings.themeFor(HalfOfDay.night), ember);
      expect(settings.themeFor(HalfOfDay.day).name, 'Nostalgia');
      expect(settings.look, Look.standard);

      // The corners are of one, and the text size of both.
      await tapOn(tester, find.text('Square'));
      await tapOn(tester, find.text('Large'));
      expect(settings.themeFor(HalfOfDay.night).corners, Corners.square);
      expect(settings.themeFor(HalfOfDay.day).corners, isNot(Corners.square));
      expect(settings.themeFor(HalfOfDay.day).textSize, TextSize.large);
      expect(settings.shownLook.textSize, TextSize.large);

      await tapOn(tester, find.text(turnOn));
      expect(settings.shownLook, Look.standard);
      expect(place, findsNothing);
    });

    testWidgets('change at times that are not the same', (tester) async {
      settings.followsDay = true;
      await open(tester);
      expect(find.text('Day from'), findsNothing);
      await tapOn(tester, find.text('At set times'));
      expect(places().first, 'Day, Daylight. From 8:00 AM');

      Future<void> pick(String from, String hour) async {
        // The day's comes first if both are the same.
        await tapOn(tester, find.text(from).first);
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, hour);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }

      await pick('8:00 AM', '7');
      expect(settings.dayFrom, 7 * 60);
      await pick('8:00 PM', '9');
      expect(settings.nightFrom, 21 * 60);
      settings.setDayTimes(day: 7 * 60, night: 9 * 60);
      await tester.pump();
      await pick('9:00 AM', '7');
      expect(find.textContaining('Choose two different times'), findsOne);
      expect((settings.dayFrom, settings.nightFrom), (7 * 60, 9 * 60));
      await pick('7:00 AM', '6');
      expect(find.textContaining('Choose two different times'), findsNothing);
      expect((settings.dayFrom, settings.nightFrom), (6 * 60, 7 * 60));
    });

    testWidgets('say when the system does not', (tester) async {
      settings.followsDay = true;
      await open(tester);
      settings.systemSaysLightOrDark = false;
      await tester.pump();
      expect(find.textContaining('This system does not say it'), findsOne);
      expect(find.text('Day from'), findsOne);
      expect(places().first, 'Day, Daylight. From 8:00 AM');
    });

    testWidgets('lose one that is deleted, until it is back', (tester) async {
      final mine = ember.copyWith(name: 'Lava');
      settings
        ..followsDay = true
        ..saveTheme(mine)
        ..setThemeFor(HalfOfDay.night, mine);
      await open(tester);
      await tapOn(tester, find.byTooltip('Delete Lava'));
      expect(
        find.text('Lava is deleted, so the night uses Null9 dark.'),
        findsOne,
      );
      expect(settings.themeFor(HalfOfDay.night).name, 'Null9 dark');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(settings.themeFor(HalfOfDay.night), mine);
      expect(settings.themes, [mine]);
    });

    testWidgets('get one back also while they are off', (tester) async {
      final mine = ember.copyWith(name: 'Lava');
      settings
        ..saveTheme(mine)
        ..setThemeFor(HalfOfDay.night, mine);
      await open(tester);
      await tapOn(tester, find.byTooltip('Delete Lava'));
      expect(find.text('Lava is deleted.'), findsOne);
      expect(settings.themeFor(HalfOfDay.night).name, 'Null9 dark');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(settings.themeFor(HalfOfDay.night), mine);
    });

    testWidgets('say that an interface goes along', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      settings
        ..followsDay = true
        ..interface = 'front_page';
      await open(tester);
      expect(find.textContaining('and an evening paper'), findsOne);
      settings.interface = 'dive';
      await tester.pumpAndSettle();
      expect(find.textContaining('at the same times'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final (size, text) in [
      (const Size(1200, 2600), 1.0),
      (const Size(390, 844), 1.0),
      (const Size(360, 844), 2.0),
    ]) {
      testWidgets('are read and pressed easily at $size, text $text', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        settings
          ..followsDay = true
          ..dayFollowsSystem = false;
        await open(tester);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await findOnLook(tester, find.text('At set times'));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });

  testWidgets(
    'shows the person their own theme while an interface has its own',
    (tester) async {
      settings.interface = 'dive';
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await open(tester);
      expect(find.textContaining('has colors of its own'), findsOne);
      settings.interface = 'command_line';
      await tester.pumpAndSettle();
      expect(find.textContaining('has colors of its own'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('changes a colour by its code, and can take it back', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('Background'));
    await tester.enterText(find.byType(TextField), '#102');
    await tester.pump();
    expect(find.text('Type a code such as #0d2b2f.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '#102030');
    await tester.pumpAndSettle();
    expect(settings.look.background, const Color(0xFF102030));
    await tapOn(tester, find.text('Cancel'));
    expect(settings.look.background, Look.standard.background);
    await tapOn(tester, find.text('Background'));
    await tester.enterText(find.byType(TextField), '#102030');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Use it'));
    expect(settings.look.background, const Color(0xFF102030));
  });

  testWidgets('changes a colour with the sliders', (tester) async {
    await open(tester);
    await tapOn(tester, find.text('Talking and mentions'));
    await tester.drag(find.byType(Slider).first, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(settings.look.accent, isNot(Look.standard.accent));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      writeColour(settings.look.accent),
    );
  });

  testWidgets('puts everything back when a colour is cancelled', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('Background'));
    await tapOn(tester, find.text('Cancel'));
    expect(settings.look, Look.standard);
  });

  testWidgets('turns off what others may show', (tester) async {
    await open(tester);
    expect(find.text('What others may show you'), findsNothing);
    settings
      ..isTestVersion = true
      ..triesLater = true;
    await tester.pumpAndSettle();
    await findOnLook(tester, find.text('Banners'));
    await tapOn(tester, find.text('Name effects and frames'));
    await tapOn(tester, find.text('Banners'));
    expect((settings.showsLooks, settings.showsBanners), (false, false));

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Your system asks for more contrast, so names have plain colors.',
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Name effects and frames'));
    expect(settings.showsLooks, isFalse);
  });

  testWidgets(
    'turns off the colors of roles and channels, and keeps the theme',
    (tester) async {
      await open(tester);
      final look = settings.look;
      await findOnLook(tester, find.text('Show role colors'));
      await tapOn(tester, find.text('Show role colors'));
      expect(settings.showsRoleColours, isFalse);
      await tester.ensureVisible(
        find.text('Show emoji and colors of channels'),
      );
      await tapOn(tester, find.text('Show emoji and colors of channels'));
      expect(settings.showsChannelLooks, isFalse);
      expect(settings.look, look);
    },
  );

  testWidgets('puts a backdrop behind the messages, and takes it away', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Backdrop color'), findsNothing);
    Future<void> choose(String name) async {
      await tapOn(tester, find.byType(DropdownButtonFormField<Scene?>));
      await tapOn(tester, find.text(name).last);
    }

    await choose('Night city');
    expect(settings.look.scene, Scene.city);
    await tester.ensureVisible(find.text('Backdrop color'));
    await tapOn(tester, find.text('Backdrop color'));
    await tester.enterText(find.byType(TextField), '#102030');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Use it'));
    expect(settings.look.sceneColour, const Color(0xFF102030));
    await choose('None');
    expect(settings.look.scene, Scene.none);
    expect(find.text('Backdrop color'), findsNothing);
  });

  testWidgets('puts a picture behind the messages, and takes it away', (
    tester,
  ) async {
    await open(tester);
    Future<void> pick(String text) async {
      await findOnLook(tester, find.text(text));
      await tester.runAsync(() async {
        await tester.tap(find.text(text));
        // The picture is drawn and packed outside of the test's own clock.
        for (var n = 0; n < 200; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
          if (find.text('Getting the picture ready').evaluate().isEmpty) break;
        }
      });
      await tester.pumpAndSettle();
    }

    picker.path = 'test/files/pictures/notes.png';
    await pick('Use your own picture');
    final picture = settings.look.picture!;
    expect(settings.look.name, 'My theme');
    expect(find.text('A picture'), findsOneWidget);
    // It is too long for the clipboard.
    expect(find.text('Copy as text'), findsNothing);

    picker.path = 'test/screens/look_page_test.dart';
    await pick('Use another picture');
    expect(find.textContaining('can not use that file'), findsOneWidget);
    expect(settings.look.picture, picture);

    picker.path = null;
    await pick('Use another picture');
    expect(settings.look.picture, picture);

    await tapOn(tester, find.byType(DropdownButtonFormField<Scene?>));
    await tapOn(tester, find.text('None').last);
    expect(settings.look.picture, isNull);
    expect(settings.look.hasBackdrop, isFalse);
  });

  testWidgets('can turn off the backgrounds of channels', (tester) async {
    await open(tester);
    final choice = find.widgetWithText(
      SwitchListTile,
      'Backgrounds of channels',
    );
    expect(choice, findsNothing);
    settings
      ..isTestVersion = true
      ..triesLater = true
      ..hideBackgroundOf('c1', isHidden: true)
      ..hideBackgroundOf('c2', isHidden: true);
    await tester.pumpAndSettle();
    await findOnLook(tester, choice);
    expect(find.text('You hid those of 2 channels.'), findsOne);
    await tapOn(tester, find.text('Show them again'));
    expect(settings.hiddenBackgrounds, 0);
    expect(find.text('Show them again'), findsNothing);
    await tapOn(tester, choice);
    expect(settings.showsBackgrounds, isFalse);
  });

  testWidgets('says why no channel has a background with more contrast', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    settings
      ..isTestVersion = true
      ..triesLater = true;
    await open(tester);
    final choice = find.widgetWithText(
      SwitchListTile,
      'Backgrounds of channels',
    );
    await findOnLook(tester, choice);
    expect(tester.widget<SwitchListTile>(choice).onChanged, isNull);
    expect(find.textContaining('so none show'), findsOne);
  });

  testWidgets('warns about colours that are hard to read', (tester) async {
    await open(tester);
    await findOnLook(tester, find.textContaining('easy to read'));
    expect(find.textContaining('easy to read'), findsOneWidget);
    settings.look = Look.standard.copyWith(text: Look.standard.background);
    await tester.pumpAndSettle();
    expect(find.textContaining('text is hard to read'), findsOneWidget);
  });

  testWidgets('imports a theme without replacing one of your own', (
    tester,
  ) async {
    final mine = ember.copyWith(name: 'Mine');
    settings.saveTheme(mine);
    await open(tester);
    final theirs = mine.copyWith(corners: Corners.square);
    files.picked = utf8.encode(writeTheme(theirs));
    await tapOn(tester, find.text('Import a file'));
    expect(settings.themes, [mine, theirs.copyWith(name: 'Mine (2)')]);
    expect(settings.look.name, 'Mine (2)');
    files.picked = utf8.encode(writeTheme(mine));
    await tapOn(tester, find.text('Import a file'));
    expect(settings.themes, hasLength(2), reason: 'it was here already');
    expect(settings.look, mine);
  });

  testWidgets('keeps one copy of a theme that is imported twice', (
    tester,
  ) async {
    settings.saveTheme(ember.copyWith(name: 'Mine'));
    await open(tester);
    files.picked = utf8.encode(
      writeTheme(Look.standard.copyWith(name: 'Mine')),
    );
    for (var i = 0; i < 2; i++) {
      await tapOn(tester, find.text('Import a file'));
      expect(settings.themes, hasLength(2));
      expect(settings.look.name, 'Mine (2)');
    }
  });

  testWidgets('changes nothing when a file is refused', (tester) async {
    settings.look = ember;
    await tester.pump();
    final before = store.saved;
    await open(tester);
    for (final bad in ['{"null9_theme": 1}', 'x' * (largestThemeFile + 1)]) {
      files.picked = utf8.encode(bad);
      await tapOn(tester, find.text('Import a file'));
      expect(find.textContaining('Nothing was changed.'), findsOneWidget);
    }
    files.failure = const ThemeFileException('The file could not be read.');
    await tapOn(tester, find.text('Import a file'));
    expect(find.textContaining('could not be read'), findsOneWidget);
    expect(settings.look, ember);
    expect(settings.themes, isEmpty);
    expect(store.saved, before);
  });

  testWidgets('shares a theme as a file and as text', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return call.method == 'Clipboard.getData' ? {'text': clipboard} : null;
      },
    );
    settings.look = Look.readyMade[1];
    await open(tester);
    await tapOn(tester, find.text('Share as a file'));
    final (name, text) = files.saved!;
    expect(name, 'night-train');
    expect(readThemeHere(utf8.encode(text)), settings.look);
    final theirs = ember.copyWith(name: 'Theirs');
    settings.look = theirs;
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Copy as text'));
    settings.look = Look.standard;
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Paste a theme'));
    expect(settings.look, theirs);
  });

  testWidgets('leaves out saving a file where that does not work', (
    tester,
  ) async {
    files.canSave = false;
    await open(tester);
    await findOnLook(tester, find.text('Copy as text'));
    expect(find.text('Share as a file'), findsNothing);
  });

  testWidgets('deletes a theme of your own, and can undo it', (tester) async {
    final mine = ember.copyWith(name: 'Mine');
    settings.saveTheme(mine);
    await open(tester);
    await tapOn(tester, find.byTooltip('Delete Mine'));
    expect(settings.themes, isEmpty);
    await tapOn(tester, find.text('Undo'));
    expect(settings.themes, [mine]);
  });

  testWidgets('says when choices could not be kept', (tester) async {
    store.isBroken = true;
    await open(tester);
    await tapOn(tester, find.text('Ember'));
    expect(find.textContaining('could not be saved'), findsOneWidget);
  });
}
