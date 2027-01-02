import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/game_sharing.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/seasons/season.dart';
import 'package:null9/seasons/season_watch.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

void main() {
  late Settings settings;
  late FakeCallService calls;
  setUp(() {
    calls = FakeCallService();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true
      ..setSeason(Season.snow, isOn: true)
      ..setFirstDayOf(Season.snow, YearDay.read('12-31')!)
      ..setLastDayOf(Season.snow, YearDay.read('12-31')!);
  });

  final onTheDay = DateTime(2026, 12, 31, 12);

  testWidgets('begins and ends with the day', (tester) async {
    var now = DateTime(2026, 12, 30, 23, 59, 30);
    final watch = SeasonWatch(settings, calls, clock: () => now);
    addTearDown(watch.dispose);
    expect(watch.season, isNull);
    now = DateTime(2026, 12, 31);
    await tester.pump(const Duration(seconds: 30));
    expect(watch.season, Season.snow);
    now = DateTime(2027);
    await tester.pump(const Duration(hours: 1));
    expect(watch.season, isNull);
  });

  testWidgets('watches no clock for people without a season', (tester) async {
    settings.setSeason(Season.snow, isOn: false);
    var looks = 0;
    final watch = SeasonWatch(
      settings,
      calls,
      clock: () {
        looks++;
        return onTheDay;
      },
    );
    addTearDown(watch.dispose);
    await tester.pump(const Duration(days: 2));
    expect(looks, 1);
  });

  testWidgets('rests while this person shares or streams', (tester) async {
    CallShare share({required bool isMine}) =>
        CallShare(id: 'x', name: 'Ann', isMine: isMine, isEncrypted: true);
    final watch = SeasonWatch(settings, calls, clock: () => onTheDay);
    addTearDown(watch.dispose);
    expect(watch.isResting, isFalse);
    calls.state.value = CallState(shares: [share(isMine: false)]);
    expect(watch.isResting, isFalse);
    calls.state.value = CallState(shares: [share(isMine: true)]);
    expect(watch.isResting, isTrue);
    calls.state.value = const CallState();
    expect(watch.isResting, isFalse);
  });

  testWidgets('rests while a game runs that Null9 may know of', (tester) async {
    var programs = <int, String>{};
    final games = GameSharing(
      settings,
      findGames: () async => [const Game.inFolder('Factorio', '/games/f')],
      findPrograms: () async => programs,
    )..isOn = true;
    addTearDown(games.dispose);
    final watch = SeasonWatch(
      settings,
      calls,
      games: games,
      clock: () => onTheDay,
    );
    addTearDown(watch.dispose);
    games.open();
    await tester.pump();
    expect(watch.isResting, isFalse);
    // Nobody picked it, so others don't see it.
    programs = {7: '/games/f/factorio'};
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(games.current, isNull);
    expect(watch.isResting, isTrue);
    programs = {};
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(watch.isResting, isFalse);
  });

  testWidgets('rests while the phone saves power, and asks only on the days', (
    tester,
  ) async {
    final power = StreamController<bool>.broadcast(sync: true);
    addTearDown(power.close);
    final watch = SeasonWatch(
      settings,
      calls,
      powerSaving: power.stream,
      clock: () => onTheDay,
    );
    addTearDown(watch.dispose);
    expect(power.hasListener, isTrue);
    power.add(true);
    expect(watch.isResting, isTrue);
    power.add(false);
    expect(watch.isResting, isFalse);
    settings.setSeason(Season.snow, isOn: false);
    await tester.pump();
    expect(power.hasListener, isFalse);
  });

  testWidgets('rests for a while where drawing takes too long', (tester) async {
    final watch = SeasonWatch(settings, calls, clock: () => onTheDay);
    addTearDown(watch.dispose);
    void draw(int milliseconds, {required int times}) =>
        tester.binding.platformDispatcher.onReportTimings!([
          for (var n = 0; n < times; n++)
            FrameTiming(
              vsyncStart: 0,
              buildStart: 0,
              buildFinish: 0,
              rasterStart: 0,
              rasterFinish: milliseconds * 1000,
              rasterFinishWallTime: 0,
            ),
        ]);
    draw(4, times: 20);
    draw(4, times: 10);
    // A few slow ones are normal.
    draw(90, times: 5);
    expect(watch.isResting, isFalse);
    draw(90, times: SeasonWatch.picturesToJudge);
    expect(watch.isResting, isTrue);
    await tester.pump(SeasonWatch.slowRest);
    expect(watch.isResting, isFalse);
  });

  testWidgets('other interfaces have none', (tester) async {
    final watch = SeasonWatch(settings, calls, clock: () => onTheDay);
    addTearDown(watch.dispose);
    settings.interface = offeredInterfaces(settings).first.id;
    expect(watch.season, isNull);
    settings.interface = null;
    expect(watch.season, Season.snow);
  });
}
