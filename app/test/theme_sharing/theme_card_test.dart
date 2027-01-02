import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/half_of_day.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/theme_file.dart';
import 'package:null9/theme/theme_picture.dart';

import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

void main() {
  final ember = Look.readyMade[2].copyWith(name: 'Lava');
  const file = SharedFile(id: 'f1', name: 'lava.null9theme', size: 400);
  late FakeNull9Api api;
  late Settings settings;

  setUp(() {
    api = FakeNull9Api()..contents['f1'] = utf8.encode(writeTheme(ember));
    settings = Settings(FakeSettingsStore());
  });

  Future<void> show(WidgetTester tester, [SharedFile shared = file]) async {
    await tester.pumpWidget(
      FileSettings(
        settings: settings,
        child: ListenableBuilder(
          listenable: settings,
          builder: (_, _) => MaterialApp(
            theme: Palette.of(settings.look).theme,
            home: Scaffold(
              body: FileList(api: api, files: [shared]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapOn(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('shows a theme, and changes nothing until asked', (tester) async {
    await show(tester);
    expect(find.text('Lava'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Preview')), findsOneWidget);
    expect(settings.look, Look.standard);
    expect(settings.themes, isEmpty);
    await tapOn(tester, 'Use this theme');
    expect(settings.look, ember);
    expect(settings.themes, [ember]);
    expect(find.text('In use'), findsOneWidget);
    await tapOn(tester, 'Undo');
    expect(settings.look, Look.standard);
    expect(settings.themes, isEmpty);
  });

  testWidgets('shows a theme with a picture, and keeps it only when used', (
    tester,
  ) async {
    final random = Random(1);
    final rough = Uint8List.fromList([
      for (var i = 0; i < 200 * 200 * 4; i++) random.nextInt(256),
    ]);
    final pictured = ember.copyWith(
      picture: ThemePicture.check(writeBackdrop(rough, 200, 200, bits: 0)),
    );
    final bytes = utf8.encode(writeTheme(pictured));
    // Large enough to be read on a thread of its own.
    expect(bytes.length, greaterThan(largestPlainTheme));
    api.contents['f1'] = bytes;
    final store = FakeSettingsStore();
    settings = Settings(store);
    await tester.runAsync(() async {
      await show(
        tester,
        SharedFile(id: 'f1', name: file.name, size: bytes.length),
      );
      for (var n = 0; n < 200 && find.text('Lava').evaluate().isEmpty; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(store.pictures, isEmpty);
    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(image, ThemePictureImage(pictured.picture!, isSmall: true));
    await tapOn(tester, 'Use this theme');
    expect(settings.look, pictured);
    expect(store.pictures.keys, [pictured.picture!.id]);
  });

  testWidgets('does not replace a theme of your own', (tester) async {
    final mine = Look.light.copyWith(name: 'Lava');
    settings.saveTheme(mine);
    await show(tester);
    await tapOn(tester, 'Use this theme');
    expect(settings.themes, [mine, ember.copyWith(name: 'Lava (2)')]);
    expect(find.text('In use'), findsOneWidget);
    await tapOn(tester, 'Undo');
    expect(settings.themes, [mine]);
  });

  testWidgets('asks for the day or the night if there is a theme for each', (
    tester,
  ) async {
    settings
      ..isTestVersion = true
      ..triesLater = true
      ..followsDay = true
      ..dayFollowsSystem = false
      ..half = HalfOfDay.day;
    await show(tester);
    await tapOn(tester, 'Use this theme');
    expect(settings.themes, isEmpty);
    await tapOn(tester, 'For the night');
    expect(settings.themeFor(HalfOfDay.night), ember);
    expect(settings.shownLook, Look.light);
    expect(find.text('Lava comes at 8:00 PM.'), findsOne);
    await tapOn(tester, 'Undo');
    expect(settings.themeFor(HalfOfDay.night), Look.standard);
    expect(settings.themes, isEmpty);

    for (final half in HalfOfDay.values) {
      expect(find.text('In use'), findsNothing);
      await tapOn(tester, 'Use this theme');
      await tapOn(tester, 'For the ${half.name}');
    }
    expect(find.text('In use'), findsOne);
    expect(settings.look, Look.standard);
  });

  testWidgets('undo keeps a theme that was here before', (tester) async {
    settings.saveTheme(ember);
    await show(tester);
    await tapOn(tester, 'Use this theme');
    await tapOn(tester, 'Undo');
    expect(settings.themes, [ember]);
  });

  testWidgets('shows a file that only says it is a theme as a file', (
    tester,
  ) async {
    api.contents['f1'] = utf8.encode('{"null9_theme": 1}');
    await show(tester);
    expect(find.text('lava.null9theme'), findsOneWidget);
    expect(find.textContaining('not a Null9 theme'), findsOneWidget);
    expect(find.text('Use this theme'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.byTooltip('Save lava.null9theme'), findsOneWidget);
  });

  testWidgets('does not load one that is too large', (tester) async {
    await show(
      tester,
      const SharedFile(
        id: 'f1',
        name: 'lava.null9theme',
        size: largestThemeFile + 1,
      ),
    );
    expect(api.log, isEmpty);
  });

  testWidgets('can be tried again after the connection failed', (tester) async {
    api.failure = const ApiException(ApiProblem.offline, 'No connection.');
    await show(tester);
    expect(find.textContaining('No connection.'), findsOneWidget);
    api.failure = null;
    await tapOn(tester, 'Try again');
    expect(find.text('Use this theme'), findsOneWidget);
  });

  testWidgets('waits to be asked when pictures do', (tester) async {
    settings.setChoice('pictures.load', false);
    await show(tester);
    expect(api.log, isEmpty);
    await tapOn(tester, 'Show');
    expect(find.text('Use this theme'), findsOneWidget);
  });
}
