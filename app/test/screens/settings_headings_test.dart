import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/permissions/server_settings.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart';
import '../help/no_help.dart';

/// The headings in [list] with the pages below each, from the top.
Map<String, List<String>> _pages(WidgetTester tester, Type list) {
  final pages = <String, List<String>>{};
  for (final widget in tester.widgetList(
    find.descendant(
      of: find.byType(list),
      matching: find.byWidgetPredicate(
        (widget) => widget is SectionHeading || widget is ListButton,
      ),
    ),
  )) {
    switch (widget) {
      case SectionHeading(:final text):
        pages[text] = [];
      // It stands below all of them.
      case ListButton(text: 'Help'):
        break;
      case ListButton(:final text):
        (pages.values.lastOrNull ?? (pages['no heading'] = [])).add(text);
    }
  }
  return pages;
}

Future<void> _pump(
  WidgetTester tester, {
  required bool has,
  bool hasStart = false,
}) {
  // Every page fits.
  tester.view
    ..physicalSize = const Size(400, 2000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(
        body: SettingsList(
          onSelected: (_, [_]) {},
          onClose: () {},
          finding: Finding(),
          help: noHelp,
          settings: Settings(FakeSettingsStore()),
          serverName: null,
          hasHotkeys: has,
          hasSoundboard: has,
          hasWhispers: has,
          hasGames: has,
          hasCardDecoding: has,
          hasTray: has,
          hasStart: hasStart,
          hasDirect: has,
          hasStatuses: has,
          hasControl: has,
          hasShortCommands: has,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the settings of Null9 stand under four headings', (
    tester,
  ) async {
    await _pump(tester, has: true);
    expect(_pages(tester, SettingsList), {
      'You': [
        'Account',
        'Status',
        'Direct messages',
        'Verified people',
        'Short commands',
      ],
      'Talking': ['Voice and sound', 'Soundboard', 'Whispers'],
      'Playing and streaming': [
        'Activity',
        'Streams',
        'Streamer mode',
        'Control pad',
      ],
      'The app': [
        'Look',
        'Notifications',
        'Hotkeys',
        'Files',
        'Window',
        'Updates',
      ],
    });
  });

  testWidgets('a page that is not there leaves the others where they are', (
    tester,
  ) async {
    await _pump(tester, has: false);
    expect(_pages(tester, SettingsList), {
      'You': ['Account', 'Verified people'],
      'Talking': ['Voice and sound'],
      'Playing and streaming': ['Streamer mode'],
      'The app': ['Look', 'Notifications', 'Files', 'Updates'],
    });
  });

  testWidgets('the page about the window is also about the start', (
    tester,
  ) async {
    await _pump(tester, has: true, hasStart: true);
    expect(
      _pages(tester, SettingsList)['The app'],
      containsAllInOrder(['Files', 'Start and window', 'Updates']),
    );
    expect(find.text('Window'), findsNothing);
    await _pump(tester, has: false, hasStart: true);
    expect(_pages(tester, SettingsList)['The app'], [
      'Look',
      'Notifications',
      'Files',
      'Start',
      'Updates',
    ]);
  });

  group('The settings of a server', () {
    late OpenApp it;
    setUp(() => it = OpenApp());

    Future<Map<String, List<String>>> open(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      return _pages(tester, ServerSettingsList);
    }

    testDesktop('stand under headings', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        isAdmin: true,
      );
      it.api.serverList = [
        serverWith(
          held: {
            ...all,
            'give_roles',
            'manage_emoji',
            'change_channel_permissions',
          },
        ),
      ];
      it.settings
        ..isTestVersion = true
        ..triesNext = true
        ..triesLater = true;
      expect(await open(tester), {
        'Server': ['Server', 'Emoji and GIFs'],
        'People': ['People', 'Roles', 'Channel permissions', 'Invites'],
        'Safety': ['Log'],
        'This machine': ['Accounts', 'Health', 'Updates'],
      });
    });

    testDesktop('have no heading without a page', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
      );
      it.api.serverList = [
        serverWith(ownerId: 'mako', held: {'view_channel', 'view_log'}),
      ];
      expect(await open(tester), {
        'Safety': ['Log'],
      });
      expect(
        find.textContaining('Who changed what.'),
        findsOneWidget,
        reason: 'the first page is open',
      );
    });
  });
}
