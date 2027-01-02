import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/games_in_common/models.dart';
import 'package:null9/games_in_common/my_games_window.dart';
import 'package:null9/games_in_common/steam.dart';

import '../activity/fake_games.dart';
import '../permissions/open_app.dart';
import 'fake_steam.dart';

void main() {
  late OpenApp it;
  late FakeGames computer;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    computer = FakeGames();
    it.games = computer.sharing(it.settings);
  });

  const hills = SharedGame('Hollow Hills');
  const trains = SharedGame('Tiny Trains');
  const kart = SharedGame('Console Kart');

  Future<void> openMyGames(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Games'));
    await tapOn(tester, button('My games'));
  }

  Future<void> openRoom(
    WidgetTester tester, {
    List<String> inCall = const ['tess', 'mako'],
  }) async {
    await it.open(tester);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', ...inCall],
      'calls': {
        'room': {for (final id in inCall) id: <String, Object>{}},
      },
    });
    await tester.pumpAndSettle();
  }

  Future<void> openLine(WidgetTester tester) =>
      tapOn(tester, find.text('Games in common'));

  /// Uses the menu of the voice channel.
  Future<void> openFromMenu(WidgetTester tester) async {
    await tester.tap(find.text('Staff room'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Find a game'));
  }

  testDesktop('shares games once the person has seen them', (tester) async {
    await openMyGames(tester);
    expect(find.text('Hollow Hills'), findsOneWidget);
    await tapOn(tester, find.text('Tiny Trains'));
    await tester.enterText(find.byType(TextField), '  Console   Kart ');
    await tapOn(tester, button('Add'));
    expect(it.api.gamesOf, isEmpty);

    await tapOn(tester, button('Share these 2 games'));
    expect(it.api.gamesOf['ann'], [kart, hills]);
    expect(find.text('You share 2 games'), findsOneWidget);
    await tapOn(tester, button('Stop sharing'));
    expect(it.api.gamesOf, isEmpty);
    expect(find.text('Share these 2 games'), findsOneWidget);
  });

  testDesktop('says how many games wait', (tester) async {
    it.api.gamesOf['ann'] = [hills];
    computer.installed = [
      ...computer.installed,
      const Game.inFolder('Zoo', '/z'),
    ];
    await openMyGames(tester);
    expect(find.textContaining('2 games turned up'), findsOneWidget);
    await tapOn(tester, button('Share all'));
    expect(it.api.gamesOf['ann'], hasLength(3));
    expect(find.textContaining('turned up'), findsNothing);
  });

  testDesktop('says so if the list did not load', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Games'));
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('My games'));
    expect(find.textContaining('did not answer'), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, button('Try again'));
    expect(find.text('Hollow Hills'), findsOneWidget);
  });

  testWidgets('works on a phone, where nothing is looked for', (tester) async {
    it.games = null;
    await openMyGames(tester, size: phone);
    expect(
      find.textContaining('on a computer, not on a phone'),
      findsOneWidget,
    );
    expect(isEnabled(tester, 'Share these games'), isFalse);
    final list = find
        .descendant(
          of: find.byType(MyGamesList),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.byType(TextField),
      200,
      scrollable: list,
    );
    await tester.enterText(find.byType(TextField), 'Console Kart');
    await tapOn(tester, button('Add'));
    await tester.scrollUntilVisible(
      button('Share this game'),
      -200,
      scrollable: list,
    );
    await tapOn(tester, button('Share this game'));
    expect(it.api.gamesOf['ann'], [kart]);
    expect(tester.takeException(), isNull);
  });

  Future<void> connectSteam(WidgetTester tester) async {
    await tapOn(tester, button('Connect Steam'));
    await tester.enterText(field('Key'), steamKey);
    await tester.enterText(
      field('Address of your Steam profile'),
      'https://steamcommunity.com/id/ann',
    );
    await tapOn(tester, button('Connect'));
  }

  testWidgets('leaves the buttons of a call in reach on a phone', (
    tester,
  ) async {
    it.games = null;
    await it.open(tester, size: phone);
    await it.session.joinCall(it.session.server!.channels.first);
    it.calls.state.value = const CallState(phase: CallPhase.inCall);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Games'));
    await tapOn(tester, button('My games'));
    final mute = find.text('Mute').hitTestable();
    await tapOn(tester, mute);
    expect(it.calls.state.value.isMuted, isTrue);
    await tapOn(tester, button('Connect Steam'));
    await tapOn(tester, find.text('Unmute').hitTestable());
    expect(it.calls.state.value.isMuted, isFalse);
    expect(find.text('Leave').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('connects Steam, and shares nothing of it by itself', (
    tester,
  ) async {
    it.api.gamesOf['ann'] = [hills];
    computer.installed = const [];
    await openMyGames(tester);
    it.steam.failure = SteamException.wrongKey;
    await connectSteam(tester);
    expect(find.text(SteamException.wrongKey.message), findsOneWidget);
    it.steam.failure = null;
    await tapOn(tester, button('Connect'));
    expect(
      find.textContaining('2 games on your Steam account'),
      findsOneWidget,
    );
    expect(find.textContaining('1 game turned up'), findsOneWidget);
    expect(it.api.gamesOf['ann'], [hills]);
    expect(it.api.log.join(), isNot(contains(steamKey)));

    await tapOn(tester, button('Disconnect'));
    expect(it.steamKey.saved, isNull);
    expect(find.textContaining('Null9 forgot the key'), findsOneWidget);
    expect(button('Cancel it on Steam').hitTestable(), findsOneWidget);
    expect(find.text('Deep Space'), findsNothing);
    expect(it.api.gamesOf['ann'], [hills]);
  });

  testDesktop('says only that the key is still there, if it is', (
    tester,
  ) async {
    await openMyGames(tester);
    await connectSteam(tester);
    it.steamKey.isBroken = true;
    await tapOn(tester, button('Disconnect'));
    expect(find.textContaining('could not be erased'), findsOneWidget);
    expect(find.textContaining('forgot the key'), findsNothing);
    expect(button('Cancel it on Steam').hitTestable(), findsOneWidget);
  });

  for (final way in ['Cancel', 'Escape']) {
    testDesktop('$way keeps nothing of what Steam still says', (tester) async {
      await openMyGames(tester);
      final hold = it.steam.hold = Completer();
      await connectSteam(tester);
      way == 'Cancel'
          ? await tester.tap(button('Cancel'))
          : await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      // The answer comes while the window still fades away.
      await tester.pump();
      hold.complete();
      await tester.pumpAndSettle();
      expect(it.steamKey.saved, isNull);
      expect(button('Connect Steam'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('whoever shares games can stop without the switch', (
    tester,
  ) async {
    await openMyGames(tester);
    await tapOn(tester, button('Share these 2 games'));
    await tapOn(tester, button('Close'));
    it.settings.triesNext = false;
    await tester.pumpAndSettle();
    await tapOn(tester, button('My games'));
    await tapOn(tester, button('Stop sharing'));
    await tapOn(tester, button('Close'));
    expect(it.api.gamesOf, isEmpty);
    expect(it.session.hasMyGames, isFalse);
  });

  testDesktop('asks for the key again when Steam wants another', (
    tester,
  ) async {
    await openMyGames(tester);
    await connectSteam(tester);
    it.steam.failure = SteamException.wrongKey;
    await tapOn(tester, button('Sync now'));
    expect(find.text('Your Steam key'), findsOneWidget);
    it.steam.failure = null;
    final other = 'B' * 32;
    await tester.enterText(field('Key'), other);
    await tapOn(tester, button('Sync'));
    expect(it.steam.keys.last, other);
    expect(it.steamKey.saved, contains(other));
  });

  testDesktop('finds a game in a long list', (tester) async {
    await openMyGames(tester);
    await tester.enterText(find.byType(TextField), 'TINY');
    await tester.pumpAndSettle();
    expect(find.text('Tiny Trains'), findsOneWidget);
    expect(find.text('Hollow Hills'), findsNothing);
  });

  testDesktop('finds games for the people in the call', (tester) async {
    it.api.gamesOf.addAll({
      'ann': [hills, trains, kart],
      'tess': [hills, trains],
      'mako': [hills, kart],
    });
    await openRoom(tester);
    await openFromMenu(tester);
    expect(find.text('You, Tess and Mako have'), findsOneWidget);
    expect(find.text('Hollow Hills'), findsOneWidget);
    expect(find.text("Mako doesn't have it"), findsOneWidget);
    expect(find.text("Tess doesn't have it"), findsOneWidget);

    // Someone else who shares nothing does not count as lacking a game.
    await tapOn(tester, button('Change people'));
    await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Vee'));
    await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Mako'));
    await tapOn(tester, button('Find games'));
    expect(find.text('You and Tess have'), findsOneWidget);
    expect(find.text('Vee is not sharing games.'), findsOneWidget);
    expect(find.text('Tiny Trains'), findsOneWidget);
    expect(find.textContaining("doesn't have it"), findsNothing);
  });

  testDesktop('shows first what several people can play', (tester) async {
    const space = SharedGame('Deep Space');
    it.api.gamesOf.addAll({
      'ann': [space, hills],
      'tess': [space, hills],
    });
    it.steam.several = {7};
    await openRoom(tester, inCall: const ['tess']);
    await it.session.steam!.connect(key: steamKey, profile: steamId);
    await openFromMenu(tester);
    expect(find.text('For several people'), findsOneWidget);
    final first = tester.getTopLeft(find.text('Hollow Hills')).dy;
    expect(
      tester.getTopLeft(find.text('For several people')).dy,
      greaterThan(first),
    );
    expect(
      tester.getTopLeft(find.text('Deep Space')).dy,
      greaterThan(tester.getTopLeft(find.text('For several people')).dy),
    );
    // About all of the person's games, and not only those in common.
    expect(it.steam.askedAbout, [
      [7, 8],
    ]);
  });

  testDesktop('asks whom to compare with outside a call', (tester) async {
    it.api.gamesOf['ann'] = [hills];
    await openRoom(tester);
    // They are in no call themselves.
    await openLine(tester);
    expect(find.text('Who wants to play?'), findsOneWidget);
    expect(isEnabled(tester, 'Find games'), isFalse);
    await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Tess'));
    await tapOn(tester, button('Find games'));
    expect(
      find.text('There is nobody to compare your games with.'),
      findsOneWidget,
    );
  });

  testDesktop('leads to the own games of someone who shares none', (
    tester,
  ) async {
    await openRoom(tester);
    it.api.gamesOf['tess'] = [hills];
    await openFromMenu(tester);
    await tapOn(tester, button('Look at my games'));
    await tapOn(tester, button('Share these 2 games'));
    await tapOn(tester, button('Close'));
    expect(find.text('You and Tess have'), findsOneWidget);
  });

  Future<void> expectNothing(WidgetTester tester) async {
    await openRoom(tester);
    expect(find.text('Games in common'), findsNothing);
    await tester.tap(find.text('Staff room'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Find a game'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Games'));
    expect(find.text('Games in common'), findsNothing);
    expect(it.api.log.where((line) => line.contains('games')), isEmpty);
  }

  testDesktop('stays out of sight unless someone tries what is coming', (
    tester,
  ) async {
    it.settings.triesNext = false;
    await expectNothing(tester);
  });

  testDesktop('stays out of sight in a stable version', (tester) async {
    it.settings.isTestVersion = false;
    await expectNothing(tester);
  });

  testDesktop('stays out of sight on an old server', (tester) async {
    it.api.account = const Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
      sharesGames: null,
    );
    await expectNothing(tester);
  });
}
