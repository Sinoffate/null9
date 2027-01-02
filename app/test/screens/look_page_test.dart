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
  late Settings settings;
  late FakeSettingsStore store;
  late _FakeFiles files;
  late _FakePicker picker;
  final ember = Look.readyMade[2];

  // Easier reading loads it where it is offered.
  setUpAll(Reading.loadFont);

  setUp(() {
    store = FakeSettingsStore();
    settings = Settings(store);
    files = _FakeFiles();
    picker = _FakePicker();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1200, 2600)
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

  final light = find.widgetWithText(SwitchListTile, 'Keep it light');

  testWidgets('has "Keep it light" first, and gives the own choices back', (
    tester,
  ) async {
    await open(tester);
    expect(light, findsNothing);
    settings
      ..isTestVersion = true
      ..triesLater = true
      ..pictureMotion = PictureMotion.always;
    await tester.pumpAndSettle();
    final switches = tester.widgetList(find.byType(SwitchListTile));
    expect(switches.first, tester.widget(light));
    await tapOn(tester, light);
    expect(settings.keepsLight, isTrue);

    final always = find.text('Always');
    await findOnLook(tester, always);
    expect(find.textContaining('because Null9 keeps it light'), findsOneWidget);
    await tester.tap(find.text('Never'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(settings.pictureMotion, PictureMotion.always);

    settings.keepsLight = false;
    await tester.pumpAndSettle();
    expect(find.textContaining('because Null9 keeps it light'), findsNothing);
    expect(settings.pictureMotion, PictureMotion.always);
    await tester.tap(find.text('Never'));
    await tester.pumpAndSettle();
    expect(settings.pictureMotion, PictureMotion.never);
  });

  testWidgets('says that the system already asks for less motion', (
    tester,
  ) async {
    settings
      ..isTestVersion = true
      ..triesLater = true;
    final dispatcher = tester.platformDispatcher;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    expect(
      find.textContaining('Your system asks for less motion'),
      findsOneWidget,
    );
  });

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
