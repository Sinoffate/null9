import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/game_servers/game_server.dart';
import 'package:null9/game_servers/game_server_words.dart';
import 'package:null9/game_servers/game_servers_page.dart';
import 'package:null9/game_servers/game_servers_view.dart';
import 'package:null9/game_shelf/shelves.dart';
import 'package:null9/games_in_common/games_in_common_view.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/page_tab.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../incidents/incident_server.dart';
import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  late String? copied;

  /// By this device. The server's clock is an hour ahead.
  var now = DateTime(2027, 1, 1, 13, 22);
  DateTime at(int hour, int minute, [int second = 0]) =>
      DateTime(2027, 1, 1, hour, minute, second);

  void show(List<GameServer> gameServers, {DateTime? askedAt}) {
    final clock = now.add(const Duration(hours: 1));
    it.api.gameServerPanel = GameServerPanel(
      now: clock,
      askedAt: askedAt ?? clock.subtract(const Duration(seconds: 12)),
      gameServers: gameServers,
    );
  }

  const world = GameServer(
    id: 'world',
    name: "Friends' world",
    game: 'Minecraft',
    protocol: 'minecraft',
    join: 'play.example.org:25565',
    players: 3,
    mostPlayers: 20,
    container: GameContainer.running,
  );
  const wipe = GameServer(
    id: 'wipe',
    name: 'Saturday wipe',
    game: 'Rust',
    protocol: 'valve',
    join: 'rust.example.org:28015',
    players: 2,
    mostPlayers: 50,
    map: 'Procedural\nMap',
  );

  setUp(() {
    now = DateTime(2027, 1, 1, 13, 22);
    it = OpenApp()
      ..api.serverList = [
        serverWith(hasParts: true, held: {...all, 'restart_game_servers'}),
      ]
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    show([world, wipe]);
    copied = null;
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    it.beforeStart = (_) {};
    await it.open(tester, size: size);
    it.session.gameServers.now = () => now;
    await it.session.gameServers.load('s1');
    await tester.pumpAndSettle();
    it.api.log.clear();
  }

  Finder row(String text) =>
      find.descendant(of: find.byType(ChannelList), matching: find.text(text));

  Future<void> openPage(WidgetTester tester, {Size size = desktop}) async {
    await open(tester, size: size);
    await tapOn(tester, row('Game servers'));
  }

  /// What the card of a game server says.
  Finder on(String name, Finder what) => find.descendant(
    of: find.byWidgetPredicate(
      (one) => one is GameServerCard && one.one.name == name,
    ),
    matching: what,
  );

  Future<void> openMenu(WidgetTester tester, String name) =>
      tapOn(tester, find.byTooltip('More for $name'));

  /// The answer that comes next.
  Future<void> hear(WidgetTester tester, List<GameServer> gameServers) async {
    show(gameServers);
    await it.session.gameServers.load('s1');
    await tester.pumpAndSettle();
  }

  group('something broke', () {
    setUp(() => it.api.serverList = [incidentServer()]);
    const silent = GameServer(
      id: 'wipe',
      name: 'Saturday wipe',
      health: GameServerHealth.down,
    );

    testDesktop('can be said beside one that does not answer', (tester) async {
      show([world, silent]);
      await openPage(tester);
      await openMenu(tester, silent.name);
      await tapOn(tester, find.text('Something broke…'));
      expect(find.text('Saturday wipe does not answer'), findsOneWidget);
      await tapOn(tester, find.text('Pick a role'));
      await tapOn(tester, find.text('Builder, 1 person'));
      await tapOn(tester, find.text('Open the channels'));
      // Its channel takes the place of the page.
      expect(it.session.channel!.id, 'text-i1');
      expect(find.byType(GameServersView), findsNothing);
      expect(find.text('You are in charge'), findsOneWidget);
    });

    testDesktop('has no place beside one that runs', (tester) async {
      await openPage(tester);
      await openMenu(tester, world.name);
      expect(find.text('Something broke…'), findsNothing);
    });

    testDesktop('is only for people who may', (tester) async {
      it.api.serverList = [incidentServer(held: all)];
      show([silent]);
      await openPage(tester);
      expect(find.byTooltip('More for ${silent.name}'), findsNothing);
    });
  });

  group('the line above the channels', () {
    testDesktop('is not there without the switch, nor asked for', (
      tester,
    ) async {
      it.settings.triesLater = false;
      await it.open(tester);
      expect(row('Game servers'), findsNothing);
      expect(it.api.gameServerLooks, 0);
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(row('Game servers'), findsOneWidget);
      await tapOn(tester, row('Game servers'));
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(find.byType(GameServersView), findsNothing);
    });

    testDesktop('is not there where the server shows none', (tester) async {
      show([]);
      await open(tester);
      expect(row('Game servers'), findsNothing);
      // An older server.
      it.api.gameServerPanel = null;
      await it.session.gameServers.load('s1');
      await tester.pumpAndSettle();
      expect(row('Game servers'), findsNothing);
      expect(it.session.gameServers.problemOf('s1'), isNull);
    });

    testDesktop('says how many play, and looks again now and then', (
      tester,
    ) async {
      await open(tester);
      expect(row('5 play'), findsOneWidget);
      show([const GameServer(id: 'a', name: 'A', players: 0)]);
      final looks = it.api.gameServerLooks;
      await tester.pump(const Duration(seconds: 90));
      expect(it.api.gameServerLooks, looks);
      await tester.pump(const Duration(seconds: 40));
      await tester.pump();
      expect(it.api.gameServerLooks, looks + 1);
      expect(row('5 play'), findsNothing);
      expect(row('Game servers'), findsOneWidget);
    });

    testDesktop('says nothing from an old answer', (tester) async {
      await open(tester);
      expect(row('5 play'), findsOneWidget);
      show([world, wipe], askedAt: DateTime(2027, 1, 1, 14, 10));
      await it.session.gameServers.load('s1');
      await tester.pumpAndSettle();
      expect(row('5 play'), findsNothing);
      expect(row('Game servers'), findsOneWidget);
    });
  });

  testDesktop('shares the page "Games" with the games in common', (
    tester,
  ) async {
    it.settings.triesNext = true;
    it.api.account = const Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
      sharesGames: true,
    );
    await open(tester);
    expect(row('Game servers'), findsNothing);
    expect(row('5 play'), findsOneWidget);
    await tapOn(tester, row('Games'));
    expect(find.byType(GameServersView), findsOneWidget);
    await tapOn(tester, find.text('In common'));
    expect(find.byType(GamesInCommonView), findsOneWidget);
    // The line leads to the tab that was open last.
    await tapOn(tester, row('netcode'));
    await tapOn(tester, row('Games'));
    expect(find.byType(GamesInCommonView), findsOneWidget);
    await tapOn(tester, find.text('Servers'));
    expect(find.byType(GameServersView), findsOneWidget);
    // Without game servers, only the other is left.
    await tapOn(tester, row('netcode'));
    await hear(tester, []);
    await tapOn(tester, row('Games in common'));
    expect(find.byType(GamesInCommonView), findsOneWidget);
    expect(find.text('Servers'), findsNothing);
  });

  testDesktop('has a tab between the shelf and the games in common', (
    tester,
  ) async {
    it.settings.triesNext = true;
    it.api
      ..account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        sharesGames: true,
      )
      ..serverList = [serverWith(hasShelf: true)]
      ..shelf.put('Factorio');
    await open(tester);
    await tapOn(tester, row('Games'));
    expect(
      [
        for (final tab in tester.widgetList<PageTab>(find.byType(PageTab)))
          tab.text,
      ],
      ['Shelf', 'Servers', 'In common'],
    );
    expect(find.text('Factorio'), findsOneWidget);
    await tapOn(tester, find.text('Servers'));
    expect(find.byType(GameServersView), findsOneWidget);
    expect(find.text('Factorio'), findsNothing);
    // A game that is open on the shelf doesn't keep the other tabs from showing.
    await tapOn(tester, find.text('Shelf'));
    await tapOn(tester, find.text('Factorio'));
    await tapOn(tester, row('netcode'));
    it.session.shelves.tab = GamesTab.servers;
    await tapOn(tester, row('Games'));
    expect(find.byType(GameServersView), findsOneWidget);
  });

  testWidgets('the three tabs fit on a small phone with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    it.settings.triesNext = true;
    it.api
      ..account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        sharesGames: true,
      )
      ..serverList = [serverWith(hasShelf: true)]
      ..shelf.put('Factorio');
    await open(tester, size: const Size(360, 640));
    await tapOn(tester, row('Games'));
    expect(find.byType(PageTab), findsNWidgets(3));
    await tapOn(tester, find.text('In common'));
    expect(find.byType(GamesInCommonView), findsOneWidget);
    await tapOn(tester, find.text('Servers'));
    expect(find.byType(GameServersView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('the page shows them in their order, and asks every 30 seconds', (
    tester,
  ) async {
    await openPage(tester);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('world'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const ValueKey('wipe'))).dy),
    );
    expect(on(world.name, find.text('3 of 20 are playing')), findsOneWidget);
    expect(on(wipe.name, find.text('Map: Procedural Map')), findsOneWidget);
    expect(find.text('Asked 12 seconds ago'), findsOneWidget);
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Asked 15 seconds ago'), findsOneWidget);
    // Nowhere on the page by itself.
    expect(find.textContaining('example.org:'), findsNothing);

    final looks = it.api.gameServerLooks;
    await tester.pump(const Duration(seconds: 30));
    expect(it.api.gameServerLooks, looks + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(minutes: 5));
    expect(it.api.gameServerLooks, looks + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(it.api.gameServerLooks, greaterThan(looks + 1));
  });

  testDesktop('a card says each state', (tester) async {
    await openPage(tester);
    const mako = 'Mako';
    GameRestart restart(DateTime at, {bool? worked = true}) =>
        GameRestart(at: at, hasWorked: worked, byId: 'mako', byName: mako);
    GameServer one({
      GameServerHealth health = GameServerHealth.up,
      GameContainer? container,
      int? players,
      int? most,
      GameRestart? last,
    }) => GameServer(
      id: 'one',
      name: 'One',
      health: health,
      container: container,
      players: players,
      mostPlayers: most,
      lastRestart: last,
      lastAnswerAt: at(13, 47),
    );
    const down = GameServerHealth.down;
    final cases = <(GameServer, String, String?)>[
      (one(players: 0, most: 20), 'Nobody is playing', null),
      (one(players: 1, most: 20), '1 of 20 is playing', null),
      (one(players: 4), '4 are playing', null),
      (one(), 'It runs', "Null9 can't see how many are playing"),
      (
        one(health: down),
        'No answer since 13:47',
        'It may be off, or still loading',
      ),
      (
        one(health: GameServerHealth.unknown),
        'Not known',
        'Last seen running at 13:47',
      ),
      (
        one(health: down, container: GameContainer.running),
        'It runs, but does not answer',
        null,
      ),
      (one(health: down, container: GameContainer.stopped), 'Stopped', null),
      (
        one(health: down, container: GameContainer.missing),
        'Not found',
        'Whoever runs this server can look at the machine',
      ),
      (
        one(
          health: down,
          container: GameContainer.restarting,
          last: restart(at(14, 20), worked: null),
        ),
        'Restarting',
        'Mako restarted it at 14:20',
      ),
      (
        one(
          players: 0,
          container: GameContainer.running,
          last: restart(at(14, 20)),
        ),
        'Nobody is playing',
        'Mako restarted it at 14:20',
      ),
      (
        one(
          health: down,
          container: GameContainer.stopped,
          last: restart(at(14, 20)),
        ),
        'Stopped',
        'Mako restarted it at 14:20',
      ),
      (
        one(
          health: down,
          container: GameContainer.stopped,
          last: restart(at(14, 10)),
        ),
        'It did not start again',
        'Mako restarted it at 14:10. Whoever runs this server has to look at '
            'the machine',
      ),
      // Stopped by hand, long after.
      (
        one(
          health: down,
          container: GameContainer.stopped,
          last: restart(at(9, 10)),
        ),
        'Stopped',
        null,
      ),
    ];
    for (final (state, text, detail) in cases) {
      await hear(tester, [state]);
      expect(on('One', find.text(text)), findsOneWidget, reason: text);
      if (detail != null) {
        expect(on('One', find.text(detail)), findsOneWidget, reason: detail);
      } else {
        expect(on('One', find.byType(Text)), findsNWidgets(2), reason: text);
      }
    }
  });

  testDesktop('old news is not shown as true', (tester) async {
    show([world], askedAt: at(14, 2));
    await openPage(tester);
    expect(
      find.textContaining('No news of the game servers since 14:02'),
      findsOneWidget,
    );
    expect(on(world.name, find.text('Not known')), findsOneWidget);
    expect(button('Copy address'), findsNothing);
    // Also when this device can't reach the server.
    await hear(tester, [world]);
    expect(on(world.name, find.text('3 of 20 are playing')), findsOneWidget);
    it.api.failure = const ApiException(ApiProblem.offline, 'No connection.');
    now = now.add(const Duration(minutes: 3));
    await it.session.gameServers.load('s1');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The game servers could not be loaded.'),
      findsOneWidget,
    );
    expect(on(world.name, find.text('Not known')), findsOneWidget);
  });

  testDesktop('"Join" looks the name up only then, and opens Steam', (
    tester,
  ) async {
    await openPage(tester);
    final looked = <String>[];
    final opened = <Uri>[];
    var found = [InternetAddress('203.0.113.7')];
    it.session.gameServers
      ..lookUp = (host) async {
        looked.add(host);
        if (found.isEmpty) throw const SocketException('No such host');
        return found;
      }
      ..openLink = (link) async {
        opened.add(link);
        return opened.length == 1;
      };
    await tester.pump(const Duration(seconds: 31));
    expect(looked, isEmpty);
    await tapOn(tester, button('Join'));
    expect(looked, ['rust.example.org']);
    expect('${opened.single}', 'steam://connect/203.0.113.7:28015');
    expect(find.byType(SnackBar), findsNothing);

    await tapOn(tester, button('Join'));
    expect(find.textContaining('Steam did not open'), findsOneWidget);
    for (final (bad, words) in [
      ([InternetAddress('127.0.0.1')], 'This address does not work.'),
      // It can be this device's connection.
      (<InternetAddress>[], 'Are you online? Try again'),
    ]) {
      ScaffoldMessenger.of(tester.element(find.byType(GameServersView)))
          .clearSnackBars();
      await tester.pumpAndSettle();
      found = bad;
      await tapOn(tester, button('Join'));
      expect(opened, hasLength(2));
      expect(find.textContaining(words), findsOneWidget);
    }
  });

  testDesktop('the address is copied or shown only on request', (tester) async {
    await openPage(tester);
    await tapOn(tester, button('Copy address'));
    expect(copied, world.join);
    expect(find.textContaining('then Direct Connection'), findsOneWidget);
    expect(find.textContaining('play.example.org'), findsNothing);

    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await openMenu(tester, world.name);
    await tapOn(tester, find.text('Show address'));
    expect(find.text(world.join!), findsNothing);
    await tapOn(tester, find.text('Show anyway'));
    expect(find.text(world.join!), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(world.join!), findsNothing);

    copied = null;
    await hear(tester, [
      const GameServer(id: 'x', name: 'X', join: 'steam://run/1'),
    ]);
    await tapOn(tester, button('Copy address'));
    expect(copied, isNull);
    await openMenu(tester, 'X');
    await tapOn(tester, find.text('Show address'));
    expect(find.textContaining('This address does not work'), findsWidgets);
    expect(find.textContaining('steam:'), findsNothing);
  });

  testWidgets('a phone copies the address of every game', (tester) async {
    await open(tester, size: phone);
    await tapOn(tester, row('Game servers'));
    expect(button('Join'), findsNothing);
    expect(button('Copy address'), findsNWidgets(2));
    await openMenu(tester, world.name);
    await tapOn(tester, find.text('Restart…'));
    expect(find.text('3 people are playing now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('the names of players are plain text, and there only if shown', (
    tester,
  ) async {
    await openPage(tester);
    await openMenu(tester, world.name);
    expect(find.text('Who is playing'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await hear(tester, [
      const GameServer(
        id: 'world',
        name: "Friends' world",
        players: 3,
        playerNames: ['CaveMako', 'tess\n\u202ebuilds'],
      ),
    ]);
    await openMenu(tester, world.name);
    await tapOn(tester, find.text('Who is playing'));
    expect(find.text('CaveMako'), findsOneWidget);
    expect(find.text('tess builds'), findsOneWidget);
    expect(find.text('and 1 more'), findsOneWidget);
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await tester.pumpAndSettle();
    expect(find.text('CaveMako'), findsNothing);
  });

  group('a restart', () {
    Future<void> ask(WidgetTester tester) async {
      await openMenu(tester, world.name);
      await tapOn(tester, find.text('Restart…'));
    }

    testDesktop('needs the permission and a container', (tester) async {
      await openPage(tester);
      await openMenu(tester, wipe.name);
      expect(find.textContaining('Restart…'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      it.api.serverList = [serverWith(hasParts: true)];
      await it.session.reload();
      await tester.pumpAndSettle();
      await openMenu(tester, world.name);
      expect(find.textContaining('Restart…'), findsNothing);
    });

    testDesktop('asks first and says who is playing, as it is now', (
      tester,
    ) async {
      await openPage(tester);
      await ask(tester);
      expect(find.text('3 people are playing now'), findsOneWidget);
      await hear(tester, [
        const GameServer(
          id: 'world',
          name: "Friends' world",
          players: 0,
          container: GameContainer.running,
        ),
      ]);
      expect(find.text('Nobody is playing now'), findsOneWidget);
      await hear(tester, [
        const GameServer(
          id: 'world',
          name: "Friends' world",
          container: GameContainer.running,
        ),
      ]);
      expect(
        find.text("Null9 can't see whether anyone is playing."),
        findsOneWidget,
      );
      // The keyboard starts on "Cancel".
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(button('Cancel'), findsNothing);
      expect(it.api.log, isNot(contains('restart world on s1')));
    });

    testDesktop('is called off with Escape', (tester) async {
      await openPage(tester);
      await ask(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(button('Cancel'), findsNothing);
    });

    testDesktop('shows how it goes, and is off for 10 minutes', (tester) async {
      await openPage(tester);
      await ask(tester);
      await tapOn(tester, button('Restart'));
      expect(it.api.log, contains('restart world on s1'));
      expect(button('Cancel'), findsNothing);
      expect(on(world.name, find.text('Restarting')), findsOneWidget);
      expect(
        on(world.name, find.text('You restarted it at 14:22')),
        findsOneWidget,
      );
      // It looks more often while one restarts.
      final looks = it.api.gameServerLooks;
      await tester.pump(const Duration(seconds: 10));
      expect(it.api.gameServerLooks, looks + 1);

      now = now.add(const Duration(seconds: 50));
      await hear(tester, [
        GameServer(
          id: 'world',
          name: world.name,
          players: 0,
          container: GameContainer.running,
          restartAgainAt: at(14, 32),
          lastRestart: GameRestart(
            at: at(14, 22),
            hasWorked: true,
            byId: 'ann',
            byName: 'Ann',
          ),
        ),
      ]);
      expect(on(world.name, find.text('Nobody is playing')), findsOneWidget);
      expect(
        on(world.name, find.text('Ann restarted it at 14:22')),
        findsOneWidget,
      );
      expect(
        tester.takeAnnouncements().map((one) => one.message),
        containsAllInOrder([
          "Friends' world is restarting",
          "Friends' world runs again",
        ]),
      );
      await openMenu(tester, world.name);
      await tester.tap(find.text('Restart…\nAgain from 14:32'));
      await tester.pumpAndSettle();
      expect(button('Cancel'), findsNothing);
    });

    testDesktop('that did not begin can be asked for again', (tester) async {
      await openPage(tester);
      await ask(tester);
      await tapOn(tester, button('Restart'));
      now = now.add(const Duration(seconds: 62));
      await hear(tester, [world]);
      expect(
        on(
          world.name,
          find.text('The restart did not begin. The program for it may be off'),
        ),
        findsOneWidget,
      );
      await ask(tester);
      expect(button('Restart'), findsOneWidget);
    });

    testDesktop('that the server refuses stays open and says why', (
      tester,
    ) async {
      await openPage(tester);
      await ask(tester);
      it.api.failure = const ApiException(
        ApiProblem.conflict,
        'This game server was restarted less than 10 minutes ago.',
      );
      await tapOn(tester, button('Restart'));
      expect(
        find.text('This game server was restarted less than 10 minutes ago.'),
        findsOneWidget,
      );
      expect(button('Cancel'), findsOneWidget);
    });
  });

  group('the settings', () {
    Finder choice(String name) => find.widgetWithText(SwitchListTile, name);

    testDesktop('choose what the server shows, at once', (tester) async {
      it.api.choices = const [
        GameServerChoice(
          id: 'world',
          name: "Friends' world",
          game: 'Minecraft',
          isChosen: true,
          canRestart: true,
        ),
        GameServerChoice(id: 'factory', name: 'The factory', isAsked: false),
      ];
      await it.openSettings(tester, 'Game servers');
      expect(find.text('Minecraft. Can be restarted'), findsOneWidget);
      expect(
        find.text("Can't be restarted. Says only whether it runs"),
        findsOneWidget,
      );
      await tapOn(tester, choice('The factory'));
      expect(it.api.log, contains('show game servers [world, factory] on s1'));
      expect(
        tester.widget<SwitchListTile>(choice('The factory')).value,
        isTrue,
      );
      await tapOn(tester, choice("Friends' world"));
      expect(it.api.log, contains('show game servers [factory] on s1'));
    });

    testDesktop('lead to the guide where nothing is set up', (tester) async {
      await it.openSettings(tester, 'Game servers');
      expect(find.text('No game servers yet'), findsOneWidget);
      Uri? opened;
      it.session.gameServers.openLink = (link) async {
        opened = link;
        return true;
      };
      await tapOn(tester, button('Open the guide'));
      expect(opened, gameServerGuide);
    });

    testDesktop('tell someone who does not run the machine nothing', (
      tester,
    ) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
      );
      it.api.choices = const [GameServerChoice(id: 'x', name: 'Hidden')];
      await it.openSettings(tester, 'Game servers');
      expect(
        find.text('Whoever runs the machine chooses these'),
        findsOneWidget,
      );
      expect(find.textContaining('Hidden'), findsNothing);
      expect(it.api.log, isNot(contains('game server choices s1')));
    });
  });

  testDesktop('the permission is there only with the switch', (tester) async {
    await open(tester);
    bool isThere() => it.session.permissionRows.any(
      (row) => row.title == 'Restart game servers',
    );
    expect(isThere(), isTrue);
    it.settings.triesLater = false;
    expect(isThere(), isFalse);
  });

  test('reads what the server sends', () {
    final panel = GameServerPanel.fromJson(const {
      'on': true,
      'asked_at': '2027-01-01T13:00:00Z',
      'now': '2027-01-01T13:00:12.5Z',
      'game_servers': [
        {
          'id': 'world',
          'name': 'World',
          'game': null,
          'protocol': 'minecraft',
          'join': null,
          'state': 'dreaming',
          'last_answer_at': null,
          'players': null,
          'most_players': null,
          'map': null,
          'player_names': ['A'],
          'container': 'dreaming',
          'restart_again_at': '2027-01-01T13:10:00Z',
          'last_restart': {
            'at': '2027-01-01T13:00:00Z',
            'ended': 'failed',
            'by': null,
          },
        },
      ],
    });
    final one = panel.gameServers.single;
    expect(one.health, GameServerHealth.unknown);
    expect(one.container, GameContainer.unknown);
    expect(one.playerNames, ['A']);
    expect(one.lastRestart!.hasWorked, isFalse);
    expect(one.lastRestart!.byName, isNull);
    expect(
      readGameServerChoices(const {'on': false, 'game_servers': []}),
      isNull,
    );
  });

  test('a text from a game server becomes one plain line', () {
    expect(oneLine(' a\r\n\tb\u202e\u200bc\u0007 '), 'a b c');
  });
}
