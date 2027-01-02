import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/celebrations/add_day.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/celebrations/own_days.dart';
import 'package:null9/profiles/profile_page.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

const _coast = OwnDay(id: 'd1', month: 12, day: 30, words: 'The coast');
const _game = OwnDay(id: 'd2', month: 5, day: 4, words: 'My first game');

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasCelebrations: true)];
  });

  void has(OwnCelebrations own) => it.api.celebrations.own['s1'] = own;

  Future<void> openPage(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(
      tester,
      size == desktop
          ? find.text('Settings')
          : find.byTooltip('Null9 settings'),
    );
    await tapOn(tester, find.text('Profile'));
    if (size != desktop) {
      await tapOn(tester, find.text('Days to celebrate'));
    }
    if (size == desktop && it.session.celebratingServers.isNotEmpty) {
      await tester.scrollUntilVisible(
        find.byType(OwnDaysList),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ProfilePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }
    it.api.log.clear();
  }

  Future<void> openAdd(WidgetTester tester, {Size size = desktop}) async {
    await openPage(tester, size: size);
    await tapOn(tester, button('Add a day'));
  }

  final window = find.byType(AddDayWindow);
  Finder inWindow(Finder what) => find.descendant(of: window, matching: what);

  Future<void> pick(WidgetTester tester, String label, String choice) async {
    await tapOn(
      tester,
      inWindow(
        find.byWidgetPredicate(
          (one) => one is InputDecorator && one.decoration.labelText == label,
        ),
      ),
    );
    if (find.text(choice).evaluate().isEmpty) {
      // The list is longer than the window.
      await tester.scrollUntilVisible(
        find.text(choice),
        200,
        scrollable: find.byType(Scrollable).last,
      );
    }
    await tapOn(tester, find.text(choice).last);
  }

  Future<void> fillIn(
    WidgetTester tester, {
    String day = '4',
    String month = 'May',
    String words = 'My first game',
  }) async {
    await pick(tester, 'Day', day);
    await pick(tester, 'Month', month);
    await tester.enterText(field('What it is, in your words'), words);
    await tester.pumpAndSettle();
  }

  testDesktop('is only there for who tries it, where a server knows it', (
    tester,
  ) async {
    it.api.serverList = [serverWith()];
    await openPage(tester);
    expect(find.text('Days to celebrate'), findsNothing);
    expect(it.api.log, isEmpty);
  });

  testDesktop('starts empty, with the years off', (tester) async {
    await openPage(tester);
    expect(find.text('No days yet'), findsOne);
    expect(find.text('Nobody else can add one for you.'), findsOne);
    expect(
      find.text(
        'In nullHybrid, on the day you joined. It says how many years.',
      ),
      findsOne,
    );
    final years = find.widgetWithText(
      SwitchListTile,
      'Celebrate my years as a member',
    );
    expect(tester.widget<SwitchListTile>(years).value, isFalse);
    await tapOn(tester, years);
    expect(it.api.log.first, 'celebrate years on s1 true');
    expect(tester.widget<SwitchListTile>(years).value, isTrue);
  });

  testDesktop('lists days in the order of the year, and removes one', (
    tester,
  ) async {
    has(const OwnCelebrations(days: [_coast, _game], isOn: true));
    await openPage(tester);
    expect(
      tester.getTopLeft(find.text('4 May')).dy,
      lessThan(tester.getTopLeft(find.text('30 December')).dy),
    );
    expect(find.text('In nullHybrid'), findsNWidgets(2));
    await tapOn(tester, find.byTooltip('Options for The coast'));
    await tapOn(tester, find.text('Remove'));
    expect(it.api.log.first, 'remove day d1 from s1');
    expect(find.text('30 December'), findsNothing);
    expect(find.text('4 May'), findsOne);
  });

  testDesktop('says what went wrong, and keeps what is there', (tester) async {
    has(const OwnCelebrations(days: [_coast]));
    await openPage(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, find.byTooltip('Options for The coast'));
    await tapOn(tester, find.text('Remove'));
    expect(find.textContaining('The server did not answer'), findsOne);
    expect(find.text('30 December'), findsOne);
  });

  testDesktop('adds a day', (tester) async {
    has(const OwnCelebrations(isOn: true, channelId: 'netcode'));
    await openAdd(tester);
    bool mayAdd() => isEnabled(tester, 'Add it');
    expect(mayAdd(), isFalse);
    await pick(tester, 'Day', '4');
    await pick(tester, 'Month', 'May');
    expect(mayAdd(), isFalse);
    await tester.enterText(field('What it is, in your words'), '   ');
    await tester.pumpAndSettle();
    expect(mayAdd(), isFalse);
    await tester.enterText(field('What it is, in your words'), ' My game ');
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Everyone who can see netcode reads your name and these words on that '
        'day, every year until you remove it. Null9 never asks for a year.',
      ),
      findsOne,
    );
    await tapOn(tester, button('Add it'));
    expect(it.api.log.first, 'add day 4.5. to s1: My game');
    expect(window, findsNothing);
    expect(find.text('4 May'), findsOne);
  });

  testDesktop('takes only days that there are', (tester) async {
    await openAdd(tester);
    await fillIn(tester, day: '31', month: 'January');
    expect(isEnabled(tester, 'Add it'), isTrue);
    await pick(tester, 'Month', 'February');
    expect(isEnabled(tester, 'Add it'), isFalse);
    await pick(tester, 'Day', '29');
    expect(isEnabled(tester, 'Add it'), isTrue);
    expect(
      find.text('In years without a 29 February, it is on the 28th.'),
      findsOne,
    );
  });

  testDesktop('takes 60 characters', (tester) async {
    await openAdd(tester);
    await fillIn(tester, words: 'x' * 61);
    final typed = tester.widget<EditableText>(
      field('What it is, in your words'),
    );
    expect(typed.controller.text.length, lessThanOrEqualTo(60));
  });

  testDesktop('keeps what was typed when it was not saved', (tester) async {
    await openAdd(tester);
    await fillIn(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Add it'));
    expect(find.text('Not saved. No connection to the server.'), findsOne);
    expect(inWindow(find.text('My first game')), findsOne);
    it.api.failure = null;
    await tapOn(tester, button('Try again'));
    expect(window, findsNothing);
    expect(find.text('4 May'), findsOne);
  });

  for (final (why, own, server, expected) in [
    (
      'there is no channel',
      const OwnCelebrations(),
      null,
      'nullHybrid has not picked a channel for this yet, so nothing shows '
          'until it does.',
    ),
    (
      'they can not see the channel',
      const OwnCelebrations(isOn: true),
      null,
      "You can't see the channel that nullHybrid picked for this, so your day "
          "won't show there.",
    ),
    (
      'they may not write there',
      const OwnCelebrations(isOn: true, channelId: 'netcode'),
      const Channel(
        id: 'netcode',
        name: 'netcode',
        kind: ChannelKind.text,
        permissions: {'view_channel'},
      ),
      "You can't write in netcode, so your day won't show there.",
    ),
    (
      'the channel only takes forms',
      const OwnCelebrations(isOn: true, channelId: 'netcode'),
      const Channel(
        id: 'netcode',
        name: 'netcode',
        kind: ChannelKind.text,
        permissions: {'view_channel', 'send_messages'},
        isFormOnly: true,
      ),
      "netcode only takes filled in forms, so your day won't show there.",
    ),
  ]) {
    testDesktop('says it before when nobody will read it: $why', (
      tester,
    ) async {
      has(own);
      if (server != null) {
        it.api.serverList = [
          serverWith(hasCelebrations: true).withChannels([server]),
        ];
      }
      await openAdd(tester);
      expect(find.text(expected), findsOne);
      expect(find.textContaining('Everyone who can see'), findsNothing);
    });
  }

  testDesktop('takes no sixth day', (tester) async {
    has(
      OwnCelebrations(
        days: [
          for (var day = 1; day <= 5; day++)
            OwnDay(id: 'd$day', month: 1, day: day, words: 'Day $day'),
        ],
      ),
    );
    await openPage(tester);
    expect(isEnabled(tester, 'Add a day'), isFalse);
    expect(
      find.text('5 days fit on a server. Remove one to add another.'),
      findsOne,
    );
  });

  testDesktop('hears when the server picks a channel', (tester) async {
    await openPage(tester);
    has(const OwnCelebrations(isOn: true, channelId: 'netcode'));
    it.live.event('server_updated', 2000);
    await tester.pumpAndSettle();
    await tapOn(tester, button('Add a day'));
    expect(find.textContaining('Everyone who can see netcode'), findsOne);
  });

  testDesktop('hides an invite in the words during a stream', (tester) async {
    has(
      const OwnCelebrations(
        days: [
          OwnDay(
            id: 'd1',
            month: 12,
            day: 30,
            words: 'Join https://voice.example.org/#c0de',
          ),
        ],
      ),
    );
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await openPage(tester);
    expect(find.text('Join (invite hidden)'), findsOne);
    expect(find.byTooltip('Options for Join (invite hidden)'), findsOne);
    expect(find.textContaining('c0de'), findsNothing);
  });

  testWidgets('has a page of its own on a phone', (tester) async {
    has(const OwnCelebrations(days: [_coast], isOn: true));
    await openAdd(tester, size: phone);
    final handle = tester.ensureSemantics();
    expect(tester.takeException(), isNull);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await fillIn(tester);
    await tapOn(tester, button('Add it'));
    expect(find.byType(OwnDaysList), findsOne);
    expect(find.text('4 May'), findsOne);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });
}
