import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/activity_news.dart';
import 'package:null9/activity/game_activity.dart';
import 'package:null9/activity/game_sharing.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/api/models.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import 'fake_games.dart';

void main() {
  late FakeGames computer;
  late GameSharing games;
  late List<Json?> told;
  late ActivityNews news;
  setUp(() {
    computer = FakeGames();
    games = computer.sharing(Settings(FakeSettingsStore()));
    for (final game in [hills, trains]) {
      games.setPicked(game, isPicked: true);
    }
    told = [];
    news = ActivityNews(
      games,
      (message) => told.add(message['activity'] as Json?),
    );
  });

  Future<void> pass(WidgetTester tester, int seconds) =>
      tester.pump(Duration(seconds: seconds));

  /// Ends everything that would go on after the test.
  void end() => news.dispose();

  List<Object?> names() => [for (final activity in told) activity?['name']];

  testWidgets('looks at nothing until it is turned on', (tester) async {
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 60);
    expect((computer.looks, computer.door.say), (0, null));
    expect(told, isEmpty);

    games.isOn = true;
    await pass(tester, 1);
    expect(names(), ['Hollow Hills']);
    expect(computer.door.say, isNotNull);

    // Turning it off counts at once, and nothing goes on.
    games.isOn = false;
    expect(names(), ['Hollow Hills', null]);
    final looks = computer.looks;
    await pass(tester, 60);
    expect((computer.looks, computer.door.say), (looks, null));
    end();
    expect(told, hasLength(2));
  });

  testWidgets('says which game started last, and when it ended', (
    tester,
  ) async {
    games.isOn = true;
    await pass(tester, 1);
    expect(told, isEmpty);
    computer.programs = {5: '/games/hills/hills', 6: '/usr/bin/bash'};
    await pass(tester, 10);
    computer.programs = {...computer.programs, 7: '/games/trains/trains'};
    await pass(tester, 10);
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 10);
    computer.programs = {};
    await pass(tester, 10);
    expect(names(), ['Hollow Hills', 'Tiny Trains', 'Hollow Hills', null]);
    // It never stopped.
    expect(told[2]!['since'], told[0]!['since']);
    end();
  });

  testWidgets('adds what the game says, but not too often', (tester) async {
    games.isOn = true;
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 1);
    final say = computer.door.say!;
    // Nobody knows this program.
    say(99, const GameDetails(state: 'Private'));
    for (var i = 0; i < 20; i++) {
      say(5, GameDetails(state: 'Level $i', party: (size: 1, max: 2)));
    }
    expect(told, hasLength(1));
    await pass(tester, 5);
    expect(told, hasLength(2));
    expect(told.last!['state'], 'Level 19');
    expect(told.last!['party'], [1, 2]);

    games.hasDetails = false;
    await pass(tester, 5);
    expect(told.last!.keys, unorderedEquals(['name', 'since']));
    expect(computer.door.say, isNull);
    end();
  });

  testWidgets('tells only of the games that the person picked', (tester) async {
    for (final game in [hills, trains]) {
      games.setPicked(game, isPicked: false);
    }
    games.isOn = true;
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 10);
    expect(told, isEmpty);
    // Nor does it take the place of Discord for nothing.
    expect(computer.door.say, isNull);

    games.setPicked(trains, isPicked: true);
    expect(computer.door.say, isNotNull);
    computer.door.say!(5, const GameDetails(state: 'Private'));
    await pass(tester, 5);
    expect(told, isEmpty);
    computer.programs = {5: '/games/hills/hills', 6: '/games/trains/trains'};
    await pass(tester, 10);
    expect(names(), ['Tiny Trains']);
    games.setPicked(trains, isPicked: false);
    expect(names(), ['Tiny Trains', null]);
    games.setPicked(hills, isPicked: true);
    await pass(tester, 5);
    expect(names().last, 'Hollow Hills');
    end();
  });

  testWidgets('turns all games on or off at once', (tester) async {
    games
      ..setAllPicked(arePicked: false)
      ..isOn = true;
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 1);
    expect((games.pickedCount, told.length), (0, 0));

    games.setAllPicked(arePicked: true);
    expect(games.pickedCount, 2);
    expect(names(), ['Hollow Hills']);

    // A game that is not on this computer now is turned off with the others.
    const gone = Game.inFolder('Gone Game', '/games/gone');
    games.setPicked(gone, isPicked: true);
    games.setAllPicked(arePicked: false);
    expect((games.pickedCount, names().last), (0, null));
    expect(games.isPicked(gone), isFalse);
    expect(computer.door.say, isNull);
    end();
  });

  testWidgets('a game that is found later is off too', (tester) async {
    const later = Game.inFolder('Later Game', '/games/later');
    games.isOn = true;
    await pass(tester, 1);
    games.setAllPicked(arePicked: true);
    computer
      ..installed = [...computer.installed, later]
      ..programs = {5: '/games/later/later'};
    for (var i = 0; i < 61; i++) {
      await pass(tester, 10);
    }
    expect(games.games, contains(later));
    expect(games.isPicked(later), isFalse);
    expect(told, isEmpty);
    end();
  });

  testWidgets('counts a program that the person added', (tester) async {
    games.isOn = true;
    computer.programs = {5: '/home/ann/emulator'};
    await pass(tester, 1);
    games.add('Old Game', '/home/ann/emulator');
    expect(names(), ['Old Game']);
    expect(games.games!.map((game) => game.name), [
      'Old Game',
      'Hollow Hills',
      'Tiny Trains',
    ]);
    // Under another name, the first one counts for nothing any more.
    games.add('Older Game', '/home/ann/emulator');
    await pass(tester, 5);
    expect(names().last, 'Older Game');
    const older = Game.program('Older Game', '/home/ann/emulator');
    expect(games.added, [older]);
    expect(
      games.isPicked(const Game.program('Old Game', '/home/ann/emulator')),
      isFalse,
    );
    games.remove(older);
    expect(names().last, isNull);
    expect(games.isPicked(older), isFalse);
    end();
  });

  testWidgets('says it again after a new connection', (tester) async {
    games.isOn = true;
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 1);
    news.reconnected();
    expect(names(), ['Hollow Hills', 'Hollow Hills']);
    // Signing out.
    end();
    expect(names().last, isNull);
    final looks = computer.looks;
    await pass(tester, 60);
    expect(computer.looks, looks);
  });
}
