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

  testWidgets('never tells of a hidden game', (tester) async {
    games.setHidden(hills, isHidden: true);
    games.isOn = true;
    computer.programs = {5: '/games/hills/hills'};
    await pass(tester, 1);
    expect(told, isEmpty);
    computer.programs = {5: '/games/hills/hills', 6: '/games/trains/trains'};
    await pass(tester, 10);
    expect(names(), ['Tiny Trains']);
    games.setHidden(trains, isHidden: true);
    expect(names(), ['Tiny Trains', null]);
    games.setHidden(hills, isHidden: false);
    await pass(tester, 5);
    expect(names().last, 'Hollow Hills');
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
    games.remove(const Game.program('Old Game', '/home/ann/emulator'));
    expect(names(), ['Old Game', null]);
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
