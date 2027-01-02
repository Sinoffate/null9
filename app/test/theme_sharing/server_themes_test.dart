import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/theme_file.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// [by] shared [look] with the server.
  void shared(Look look, {String by = 'tess', String? id}) {
    final theme = ServerTheme(
      id: id ?? 'x${it.api.themeFiles.length}',
      name: look.name,
      sharedBy: by,
    );
    it.api.themeFiles[theme.id] = utf8.encode(writeTheme(look));
    it.api.themeList = [theme, ...it.api.themeList!];
  }

  Future<void> openThemes(
    WidgetTester tester, {
    Size size = const Size(1200, 1400),
  }) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tester.scrollUntilVisible(
      settingsPage('Look'),
      200,
      scrollable: find
          .descendant(
            of: find.descendant(
              of: find.byType(SettingsList),
              matching: find.byType(ListView),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapOn(tester, settingsPage('Look'));
    final themes = find.text('Themes on nullHybrid');
    await findOnLook(tester, themes);
    await tapOn(tester, themes);
  }

  final lava = Look.readyMade[2].copyWith(name: 'Lava');
  final mine = Look.readyMade[1].copyWith(name: 'Mine');

  testDesktop('shows who shared a theme, and lets anyone use it', (
    tester,
  ) async {
    shared(lava);
    await openThemes(tester);
    expect(find.text('Lava'), findsOneWidget);
    expect(find.text('Shared by Tess'), findsOneWidget);
    expect(it.settings.look, Look.standard);
    await tapOn(tester, find.text('Use this theme'));
    expect(it.settings.look, lava);
    expect(find.text('In use'), findsOneWidget);
    await tapOn(tester, find.text('Undo'));
    expect(it.settings.look, Look.standard);
  });

  testDesktop('shares the theme that is in use, once', (tester) async {
    it.settings.look = mine;
    await openThemes(tester);
    expect(find.text('Nobody shared a theme here yet.'), findsOneWidget);
    await tapOn(tester, find.text('Share Mine'));
    expect(readThemeHere(it.api.themeFiles['t1']!), mine);
    expect(find.text('Shared by you'), findsOneWidget);
    expect(isEnabled(tester, 'Share Mine'), isFalse);
    // The app has it already.
    expect(it.api.log, isNot(contains('theme t1 of s1')));
  });

  testDesktop('says why it could not be shared, and keeps the list', (
    tester,
  ) async {
    shared(lava);
    await openThemes(tester);
    it.api.failure = const ApiException(
      ApiProblem.conflict,
      'This server has too many themes.',
    );
    await tapOn(tester, find.text('Share Null9 dark'));
    expect(find.text('This server has too many themes.'), findsOneWidget);
    expect(find.text('Lava'), findsOneWidget);
    expect(isEnabled(tester, 'Share Null9 dark'), isTrue);
  });

  testDesktop('asks before it takes a theme out for everyone', (tester) async {
    shared(lava);
    await openThemes(tester);
    await tapOn(tester, find.byTooltip('Take Lava out of the list'));
    await tapOn(tester, find.text('Cancel'));
    expect(find.text('Lava'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Take Lava out of the list'));
    await tapOn(tester, find.text('Take it out'));
    expect(it.api.themeList, isEmpty);
    expect(find.text('Lava'), findsNothing);
  });

  testDesktop('offers only what the person may do', (tester) async {
    it.api.serverList = [
      serverWith(held: const {'send_messages'}),
    ];
    shared(lava);
    shared(mine, by: 'ann');
    await openThemes(tester);
    expect(find.text('Share Null9 dark'), findsNothing);
    expect(find.byTooltip('Take Lava out of the list'), findsNothing);
    expect(find.byTooltip('Take Mine out of the list'), findsOneWidget);
  });

  testDesktop('says that an older server can not keep themes', (tester) async {
    it.api.themeList = null;
    await openThemes(tester);
    expect(find.textContaining('can not keep themes yet'), findsOneWidget);
    expect(find.text('Share Null9 dark'), findsNothing);
  });

  testDesktop('shows a theme that this app can not use by name', (
    tester,
  ) async {
    shared(lava, id: 'x');
    it.api.themeFiles['x'] = utf8.encode('{"null9_theme": 9}');
    await openThemes(tester);
    expect(find.text('Lava'), findsOneWidget);
    expect(find.textContaining('needs a newer version'), findsOneWidget);
    expect(find.text('Use this theme'), findsNothing);
  });

  int loads() => it.api.log.where((line) => line.startsWith('theme x')).length;

  testDesktop('loads a few at a time', (tester) async {
    for (var i = 0; i < 7; i++) {
      shared(lava.copyWith(name: 'Lava $i'));
    }
    await openThemes(tester);
    expect(loads(), 6);
    await tapOn(tester, find.text('Show more'));
    expect(loads(), 7);
    expect(find.text('Show more'), findsNothing);
  });

  testDesktop('waits to be asked when pictures do', (tester) async {
    it.settings.setChoice('pictures.load', false);
    shared(lava);
    await openThemes(tester);
    expect(loads(), 0);
    await tapOn(tester, find.text('Show'));
    expect(find.text('Use this theme'), findsOneWidget);
  });

  testDesktop('can be asked again when the connection fails', (tester) async {
    shared(lava);
    await it.open(tester, size: const Size(1200, 1400));
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Look'));
    it.api.failure = ApiException.offline;
    await findOnLook(tester, find.text('Themes on nullHybrid'));
    await tapOn(tester, find.text('Themes on nullHybrid'));
    expect(find.text(ApiException.offline.message), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('Lava'), findsOneWidget);
  });

  testDesktop('fits on a small screen with large text', (tester) async {
    shared(lava);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openThemes(tester, size: const Size(360, 700));
    expect(tester.takeException(), isNull);
    expect(find.text('Shared by Tess'), findsOneWidget);
  });
}
