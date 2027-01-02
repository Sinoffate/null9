import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/quiet_connection.dart';
import 'package:null9/shared_saves/world.dart';
import 'package:null9/shared_saves/world_api.dart';
import 'package:null9/shared_saves/world_windows.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import 'fake_world_api.dart';
import 'fake_world_places.dart';
import 'zip_files.dart';

void main() {
  late OpenApp it;
  late FakeWorldApi worlds;
  late FakeWorld winter;
  late String folder;
  late FakeWorldPlaces places;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasShelf: true, hasSharedWorlds: true)];
    it.worldPlaces = places = FakeWorldPlaces();
    addTearDown(places.clean);
    folder = places.folder('winter');
    worlds = it.api.worlds;
    winter = worlds.put(it.api.shelf.put('Factorio').id, 'The long winter');
  });

  WorldNotice notice(WorldNews kind, {String? by, DateTime? at}) => WorldNotice(
    worldId: winter.id,
    worldName: 'The long winter',
    gameId: winter.gameId,
    gameName: 'Factorio',
    serverId: 's1',
    serverName: 'nullHybrid',
    kind: kind,
    at: at ?? DateTime(2027, 1, 1, 21, 10),
    byName: by,
  );

  Future<void> changed(WidgetTester tester) async {
    it.live.push({'type': 'world_notices_changed'});
    await tester.pumpAndSettle();
  }

  testDesktop('whoever had one for a day is reminded once', (tester) async {
    worlds.news = [notice(WorldNews.stillYours)];
    await it.open(tester);
    final shown = it.notices.visible.entries.single;
    expect(shown.value.title, 'You still have The long winter');
    expect(shown.value.lockedTitle, 'A shared world');
    expect(shown.value.lockedBody, isNot(contains('winter')));
    it.notices.visible.clear();
    await changed(tester);
    expect(it.notices.visible, isEmpty);
    // "Not yet" is an answer for all devices.
    it.notices.press(shown.key, 'later');
    await tester.pumpAndSettle();
    expect(worlds.news, isEmpty);
  });

  testDesktop('the reminder opens the window that gives it back', (
    tester,
  ) async {
    worlds.give(winter, zip([ZipEntry('level.dat', data: utf8.encode('one'))]));
    await it.open(tester);
    await tapOn(tester, find.text('Game shelf').first);
    await tapOn(tester, find.text('Factorio'));
    places.picked = folder;
    await tapOn(tester, find.text('Take it'));
    await tapOn(tester, find.text('Choose…'));
    await tapOn(tester, find.text('Take it').last);
    for (
      var i = 0;
      i < 100 && find.text('You have it').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    File('$folder/level.dat').writeAsStringSync('two');
    worlds.news = [notice(WorldNews.stillYours)];
    await changed(tester);
    it.notices.press(it.notices.visible.keys.single, 'give');
    await tester.pumpAndSettle();
    expect(find.byType(GiveWindow), findsOneWidget);
    expect(it.notices.visible, isEmpty);
  });

  testDesktop('someone hears who released their world, and it opens', (
    tester,
  ) async {
    await it.open(tester);
    worlds.news = [notice(WorldNews.released, by: 'Vee')];
    await changed(tester);
    final shown = it.notices.visible.entries.single;
    expect(shown.value.title, 'Vee released The long winter');
    it.notices.click(shown.key);
    await tester.pumpAndSettle();
    expect(find.text('Shared worlds'), findsOneWidget);
    expect(worlds.news, isEmpty);
  });

  testDesktop('it goes when the server takes it back', (tester) async {
    worlds.news = [notice(WorldNews.stillYours)];
    await it.open(tester);
    expect(it.notices.visible, hasLength(1));
    worlds.news = [];
    await changed(tester);
    expect(it.notices.visible, isEmpty);
  });

  testDesktop('it waits for the end of streamer mode', (tester) async {
    await it.open(tester);
    void mode({required bool on}) => StreamerMode.setUse(
      it.settings,
      on ? StreamerModeUse.always : StreamerModeUse.never,
    );
    mode(on: true);
    await tester.pumpAndSettle();
    worlds.news = [notice(WorldNews.released, by: 'Vee')];
    await changed(tester);
    expect(it.notices.visible, isEmpty);
    mode(on: false);
    await tester.pumpAndSettle();
    expect(it.notices.visible, hasLength(1));
    // What is there goes away for as long as others can see it.
    mode(on: true);
    await tester.pumpAndSettle();
    expect(it.notices.visible, isEmpty);
  });

  testDesktop('it waits for the end of do not disturb', (tester) async {
    it.api.notifications = const NotificationSettings(doNotDisturb: true);
    worlds.news = [notice(WorldNews.stillYours)];
    await it.open(tester);
    expect(it.notices.visible, isEmpty);
    it.api.notifications = const NotificationSettings();
    it.live.push({'type': 'notifications_changed'});
    await tester.pumpAndSettle();
    expect(it.notices.visible, hasLength(1));
  });

  testDesktop('there are none without the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    worlds.news = [notice(WorldNews.stillYours)];
    await it.open(tester);
    expect(it.notices.visible, isEmpty);
    expect(it.api.log, isNot(contains('world notices')));
  });

  test('a phone in the background gets them with the rest', () {
    final json = {
      'notices': <Object>[],
      'worlds': [
        {
          'world_id': 'w1',
          'world_name': 'The long winter',
          'game_id': 'g1',
          'game_name': 'Factorio',
          'server_id': 's1',
          'server_name': 'nullHybrid',
          'kind': 'released',
          'by_name': 'Vee',
          'at': '2026-12-30T18:20:00Z',
        },
      ],
    };
    expect(readNotices(json), isNotNull);
    expect(readWorldNotices(json['worlds']).single.byName, 'Vee');
    expect(readWorldNotices(null), isEmpty);
  });
}
