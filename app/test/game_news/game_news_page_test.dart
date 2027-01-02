import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show EditableText, Size;
import 'package:null9/api/null9_api.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/game_news/news_window.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../activity/fake_games.dart';
import '../permissions/open_app.dart';

const rust = NewsGame(
  id: 'g1',
  appId: 252490,
  name: 'Rust',
  channelId: 'netcode',
  works: true,
);

void main() {
  late OpenApp it;
  late FakeGames computer;
  setUp(() {
    it = OpenApp();
    computer = FakeGames();
    it.api.serverList = [serverWith(hasGameNews: true)];
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.games = computer.sharing(it.settings);
    it.api.gameNews.games = [rust];
  });

  Future<void> openPage(WidgetTester tester, {Size size = desktop}) =>
      it.openSettings(tester, 'Game news', size: size);
  Future<void> openMenu(WidgetTester tester) =>
      tapOn(tester, find.byTooltip('What to do with Rust'));
  Future<void> openWindow(WidgetTester tester) async {
    await openPage(tester);
    await tapOn(tester, find.text('Add a game'));
    it.api.log.clear();
  }

  Finder inWindow(Finder finder) =>
      find.descendant(of: find.byType(NewsWindow), matching: finder);

  group('the entry in the settings', () {
    Future<Finder> entry(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      return settingsPage('Game news');
    }

    testDesktop('is there while the host has it on', (tester) async {
      it.api.gameNews.games = [];
      expect(await entry(tester), findsOneWidget);
      expect(find.text('Connections'), findsOneWidget);
    });

    testDesktop('is there for games from before', (tester) async {
      it.api.gameNews.isOn = false;
      expect(await entry(tester), findsOneWidget);
    });

    testDesktop('is missing while there is nothing to choose', (tester) async {
      it.api.gameNews
        ..isOn = false
        ..games = [];
      expect(await entry(tester), findsNothing);
      // The heading stays for the other page below it.
      expect(find.text('Game servers'), findsOneWidget);
    });

    testDesktop('is missing on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      expect(await entry(tester), findsNothing);
      expect(it.api.log, isNot(contains('game news s1')));
    });

    testDesktop('is missing without the switch', (tester) async {
      it.settings.triesLater = false;
      expect(await entry(tester), findsNothing);
      expect(it.api.log, isNot(contains('game news s1')));
    });

    testDesktop('is missing for those who do not manage the server', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(held: {'view_channel', 'manage_roles'}, hasGameNews: true),
      ];
      expect(await entry(tester), findsNothing);
    });
  });

  testDesktop('streamer mode hides an invite in the name of a game', (
    tester,
  ) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    it.api.gameNews.games = [
      const NewsGame(
        id: 'g1',
        appId: 1,
        name: 'Join voice.example.org#c0de',
        channelId: 'netcode',
      ),
    ];
    await openPage(tester);
    expect(find.text('Join (invite hidden)'), findsOneWidget);
    await tapOn(tester, find.byTooltip('What to do with Join (invite hidden)'));
    await tapOn(tester, find.text('Take it off'));
    expect(find.text('News of Join (invite hidden) is off.'), findsOneWidget);
    expect(find.textContaining('c0de'), findsNothing);
  });

  testDesktop('lists the games, where they go, and what Steam said', (
    tester,
  ) async {
    it.api.gameNews.games = [
      rust,
      const NewsGame(
        id: 'g2',
        appId: 2,
        name: 'Terraria',
        channelId: 'roadmap',
        onlyUpdates: false,
        works: false,
      ),
      const NewsGame(id: 'g3', appId: 3, name: 'Valheim', channelId: 'netcode'),
    ];
    await openPage(tester);
    expect(find.text('netcode, only updates'), findsNWidgets(2));
    expect(
      find.text('roadmap, everything the maker announces'),
      findsOneWidget,
    );
    expect(
      find.textContaining('The last answer from Steam did not work'),
      findsOneWidget,
    );
    expect(find.text('Waits for the first answer from Steam'), findsOneWidget);
    expect(find.textContaining('at most every 30 minutes'), findsOneWidget);
  });

  testDesktop('looks again by itself, and after a change elsewhere', (
    tester,
  ) async {
    await openPage(tester);
    it.api.gameNews.games = [];
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('No games yet'), findsOneWidget);
    it.api.gameNews.games = [rust];
    it.live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 2001,
      'kind': 'channels_changed',
    });
    await tester.pumpAndSettle();
    expect(find.text('Rust'), findsOneWidget);
  });

  testDesktop('says that the host turned it off, and stays open', (
    tester,
  ) async {
    it.api.gameNews.isOn = false;
    await openPage(tester);
    expect(
      find.textContaining('Turned off by the host', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Add a game'), findsNothing);
    await openMenu(tester);
    await tapOn(tester, find.text('Take it off'));
    expect(it.api.log, contains('remove g1'));
    expect(find.text('Rust'), findsNothing);
    expect(
      find.textContaining('Turned off by the host', findRichText: true),
      findsOneWidget,
    );
    // The server would refuse it.
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('takes a game off, and undoes that', (tester) async {
    await openPage(tester);
    await openMenu(tester);
    await tapOn(tester, find.text('Take it off'));
    expect(find.text('News of Rust is off.'), findsOneWidget);
    expect(find.text('No games yet'), findsOneWidget);
    await tapOn(tester, find.text('Undo'));
    expect(
      it.api.log,
      contains('add 252490 Rust to netcode, only updates: true'),
    );
    expect(find.text('netcode, only updates'), findsOneWidget);
  });

  testDesktop('Undo goes away after ten seconds', (tester) async {
    await openPage(tester);
    await openMenu(tester);
    await tapOn(tester, find.text('Take it off'));
    await tester.pump(const Duration(seconds: 8));
    expect(find.text('Undo'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('changes a game', (tester) async {
    await openPage(tester);
    await openMenu(tester);
    await tapOn(tester, find.text('Change…'));
    expect(find.text('Steam games on this computer'), findsNothing);
    await tester.enterText(field('Name in the posts'), ' Rust 2 ');
    await tapOn(tester, find.text('Everything the maker announces'));
    await tapOn(tester, inWindow(find.text('Save')));
    expect(
      it.api.log,
      contains('change g1 Rust 2 in netcode, only updates: false'),
    );
    expect(find.byType(NewsWindow), findsNothing);
    expect(find.text('Rust 2'), findsOneWidget);
  });

  group('choosing a game', () {
    testDesktop('offers those of Steam on this computer', (tester) async {
      await openWindow(tester);
      expect(find.text('Steam games on this computer'), findsOneWidget);
      expect(isEnabled(tester, 'Add it'), isFalse);
      await tapOn(tester, inWindow(find.text('Hollow Hills')));
      await tapOn(tester, find.text('Add it'));
      // Nothing of the list goes to the server but the one that was chosen.
      expect(it.api.log.where((line) => line.startsWith('add')), [
        'add 1604030 Hollow Hills to netcode, only updates: true',
      ]);
      expect(find.byType(NewsWindow), findsNothing);
      expect(find.text('Hollow Hills'), findsOneWidget);
    });

    testDesktop('has a search box above eight', (tester) async {
      await openWindow(tester);
      expect(field('Search your games'), findsNothing);
      await tapOn(tester, inWindow(find.text('Cancel')));
      computer.steam = [
        for (var i = 1; i <= 9; i++) (number: i, name: 'Game $i'),
      ];
      await tapOn(tester, find.text('Add a game'));
      await tester.enterText(field('Search your games'), 'game 7');
      await tester.pumpAndSettle();
      expect(find.text('Game 7'), findsOneWidget);
      expect(find.text('Game 1'), findsNothing);
      await tester.enterText(field('Search your games'), 'no such');
      await tester.pumpAndSettle();
      expect(find.text('No game has that name.'), findsOneWidget);
    });

    testDesktop('takes the address of any other', (tester) async {
      computer.steam = [];
      await openWindow(tester);
      expect(find.text('Steam games on this computer'), findsNothing);
      final address = field('Address of its page on Steam');
      await tester.enterText(address, 'https://www.example/app/252490');
      await tester.pumpAndSettle();
      expect(
        find.textContaining("This isn't a page of a game on Steam."),
        findsOneWidget,
      );
      expect(isEnabled(tester, 'Add it'), isFalse);
      await tester.enterText(
        address,
        'store.steampowered.com/app/1604030/V_Rising',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining("This isn't a page"), findsNothing);
      expect(
        tester.widget<EditableText>(field('Name in the posts')).controller.text,
        'V Rising',
      );
      await tester.enterText(field('Name in the posts'), 'Vee');
      await tapOn(tester, find.text('Add it'));
      expect(
        it.api.log,
        contains('add 1604030 Vee to netcode, only updates: true'),
      );
    });

    testDesktop('an address takes the place of a chosen game', (tester) async {
      await openWindow(tester);
      await tapOn(tester, inWindow(find.text('Hollow Hills')));
      final address = field('Or the address of its page on Steam');
      await tester.enterText(address, 'store.steampowered.com/app/7/Seven');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Add it'));
      expect(
        it.api.log,
        contains('add 7 Seven to netcode, only updates: true'),
      );
    });

    testDesktop('offers only text channels that the person sees', (
      tester,
    ) async {
      await openWindow(tester);
      await tapOn(tester, inWindow(find.text('netcode')));
      expect(find.text('roadmap').last, findsOneWidget);
      expect(find.text('Staff room'), findsNothing);
      await tapOn(tester, find.text('roadmap').last);
      await tapOn(tester, inWindow(find.text('Hollow Hills')));
      await tapOn(tester, find.text('Add it'));
      expect(
        it.api.log,
        contains('add 1604030 Hollow Hills to roadmap, only updates: true'),
      );
    });

    testDesktop('not the same game twice for a channel', (tester) async {
      await openWindow(tester);
      await tapOn(tester, inWindow(find.text('Rust')));
      expect(
        find.text('netcode already gets the news of Rust.'),
        findsOneWidget,
      );
      expect(isEnabled(tester, 'Add it'), isFalse);
    });

    testDesktop('not more than fifty', (tester) async {
      it.api.gameNews.games = [
        for (var i = 0; i < 50; i++)
          NewsGame(id: '$i', appId: i + 1, name: 'G$i', channelId: 'netcode'),
      ];
      await openWindow(tester);
      await tapOn(tester, inWindow(find.text('Hollow Hills')));
      expect(
        find.textContaining('This server has 50 games with news'),
        findsOneWidget,
      );
      expect(isEnabled(tester, 'Add it'), isFalse);
    });

    testDesktop('stays open when it could not be saved', (tester) async {
      await openWindow(tester);
      await tapOn(tester, inWindow(find.text('Hollow Hills')));
      it.api.gameNews.refusal = ApiException.offline;
      await tapOn(tester, find.text('Add it'));
      expect(
        find.textContaining(ApiException.offline.message, findRichText: true),
        findsOneWidget,
      );
      it.api.gameNews.refusal = null;
      await tapOn(tester, find.text('Try again'));
      expect(find.byType(NewsWindow), findsNothing);
      expect(it.api.gameNews.games, hasLength(2));
    });
  });

  testWidgets('works on a phone, which has no list', (tester) async {
    it.games = null;
    await openPage(tester, size: phone);
    await tapOn(tester, find.text('Add a game'));
    expect(find.text('Steam games on this computer'), findsNothing);
    expect(field('Address of its page on Steam'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
