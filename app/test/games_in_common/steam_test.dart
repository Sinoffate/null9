import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/games_in_common/models.dart';
import 'package:null9/games_in_common/steam.dart';
import 'package:null9/games_in_common/steam_link.dart';
import 'package:null9/state/settings.dart';

import '../fake_secret_store.dart';
import '../fake_settings_store.dart';
import 'fake_steam.dart';

void main() {
  group('asking Steam', () {
    late HttpServer server;
    late HttpSteam steam;
    late Future<void> Function(HttpResponse response) answer;
    final requests = <(Uri, String?)>[];

    setUp(() async {
      requests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests.add((request.uri, request.headers.value('x-webapi-key')));
        await answer(request.response);
      });
      steam = HttpSteam(
        address: Uri.parse('http://127.0.0.1:${server.port}'),
        timeout: const Duration(milliseconds: 500),
      );
    });
    tearDown(() => server.close(force: true));

    void says(int status, [Object? body]) => answer = (response) async {
      response.statusCode = status;
      response.write(body is String ? body : jsonEncode(body));
      await response.close();
    };

    test('sends the key in a header and never in the address', () async {
      says(200, {
        'response': {
          'game_count': 3,
          'games': [
            {'appid': 7, 'name': 'Hollow  Hills', 'playtime_forever': 5},
            {'appid': 8, 'name': ''},
            {'appid': 'odd', 'name': 'Odd'},
          ],
        },
      });
      expect(await steam.gamesOf(steamId, key: steamKey), const [
        SharedGame('Hollow Hills', steamApp: 7),
      ]);
      says(200, {
        'response': {'success': 1, 'steamid': steamId},
      });
      expect(await steam.idOf('ann', key: steamKey), steamId);
      expect(requests, hasLength(2));
      for (final (address, key) in requests) {
        expect('$address', isNot(contains(steamKey)));
        expect(key, steamKey);
      }
    });

    test('asks without a key which games are for several people', () async {
      says(200, {
        'response': {
          'store_items': [
            {
              'appid': 7,
              'categories': {
                'supported_player_categoryids': [2, 38],
              },
            },
            {
              'appid': 8,
              'categories': {
                'supported_player_categoryids': [2],
              },
            },
            {'appid': 9, 'success': 15},
            {
              'appid': 10,
              'categories': {'supported_player_categoryids': 'odd'},
            },
            // Nobody asked about this one.
            {
              'appid': 11,
              'categories': {
                'supported_player_categoryids': [1],
              },
            },
            'odd',
          ],
        },
      });
      expect(await steam.forSeveral([7, 8, 9, 10]), {7});
      final (address, key) = requests.single;
      expect(key, isNull);
      expect(address.queryParameters['input_json'], contains('{"appid":7}'));
      says(200, {'response': <String, Object>{}});
      await expectLater(steam.forSeveral([7]), throwsA(SteamException.offline));
    });

    /// What every failure looks like to the person. None of it may name the key.
    Future<String> failure() async {
      try {
        await steam.gamesOf(steamId, key: steamKey);
      } on Object catch (error) {
        expect(error, isA<SteamException>());
        expect('$error', isNot(contains(steamKey)));
        expect('$error', isNot(contains(steamId)));
        return '$error';
      }
      fail('It worked.');
    }

    test('a failure never tells the key', () async {
      for (final (status, expected) in [
        (401, SteamException.wrongKey),
        (403, SteamException.wrongKey),
        (429, SteamException.busy),
        (500, SteamException.offline),
      ]) {
        says(status, 'Your key $steamKey is wrong');
        expect(await failure(), expected.message);
      }
      says(200, 'no json $steamKey');
      expect(await failure(), SteamException.offline.message);
      says(200, {'response': <String, Object>{}});
      expect(await failure(), SteamException.hidden.message);
      // Never answers.
      answer = (_) async {};
      expect(await failure(), SteamException.offline.message);
      // Breaks off.
      answer = (response) async =>
          (await response.detachSocket(writeHeaders: false)).destroy();
      expect(await failure(), SteamException.offline.message);
      await server.close(force: true);
      expect(await failure(), SteamException.offline.message);
    });

    test('takes the key nowhere else', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var visits = 0;
      other.listen((request) {
        visits++;
        request.response.close();
      });
      answer = (response) =>
          response.redirect(Uri.parse('http://127.0.0.1:${other.port}/'));
      expect(await failure(), SteamException.offline.message);
      expect(visits, 0);
    });

    test('stops reading an endless answer', () async {
      answer = (response) async {
        try {
          for (var i = 0; i < 20; i++) {
            response.add(List.filled(1024 * 1024, 0x20));
            await response.flush();
          }
          await response.close();
        } on Exception {
          // The app hung up.
        }
      };
      expect(await failure(), SteamException.offline.message);
    });
  });

  test('reads keys and profiles as people paste them', () {
    expect(readSteamKey(' $steamKey\n'), steamKey);
    for (final wrong in ['', 'abc', '${steamKey}0', 'key: $steamKey']) {
      expect(() => readSteamKey(wrong), throwsA(isA<SteamException>()));
    }
    for (final (text, id, name) in [
      (steamId, steamId, null),
      ('https://steamcommunity.com/profiles/$steamId/', steamId, null),
      ('steamcommunity.com/id/ann', null, 'ann'),
      ('https://www.steamcommunity.com/id/ann/games?tab=all', null, 'ann'),
    ]) {
      expect(readSteamProfile(text), (id: id, name: name));
    }
    for (final wrong in [
      '',
      'ann',
      'https://steamcommunity.com.example.org/id/ann',
      'https://example.org/id/ann',
      'steamcommunity.com/id/',
      'steamcommunity.com/id/a%2Fb',
      'steamcommunity.com/id/%FF',
      'steamcommunity.com/id/%',
      'steamcommunity.com/profiles/12',
    ]) {
      expect(() => readSteamProfile(wrong), throwsA(isA<SteamException>()));
    }
  });

  group('the connection', () {
    late FakeSteam steam;
    late FakeSecretStore keys;
    late FakeSettingsStore store;
    late Settings settings;
    late DateTime now;
    setUp(() {
      steam = FakeSteam();
      keys = FakeSecretStore();
      store = FakeSettingsStore();
      settings = Settings(store);
      now = DateTime(2027);
    });

    SteamLink link({String account = 'ann', bool hasStore = true}) => SteamLink(
      api: steam,
      settings: settings,
      keys: hasStore ? keys : null,
      server: 'voice.example.org',
      accountId: account,
      clock: () => now,
    );
    Future<bool> connect(SteamLink link) =>
        link.connect(key: steamKey, profile: 'steamcommunity.com/id/ann');

    test('keeps the key in the key store only', () async {
      final ann = link();
      expect(await connect(ann), isTrue);
      expect(ann.last!.games, steam.games);
      expect(keys.saved, contains(steamKey));
      for (final name in ['my_games.steam.ann', 'my_games.steam_daily.ann']) {
        expect('${settings.choice<Object>(name)}', isNot(contains(steamKey)));
      }
      steam.games = const [SharedGame('New', steamApp: 9)];
      await ann.sync();
      expect(ann.last!.games, steam.games);
    });

    test('asks for the key each time where nothing can be kept', () async {
      for (final hasStore in [false, true]) {
        keys.isBroken = true;
        final ann = link(hasStore: hasStore);
        expect(await connect(ann), isFalse);
        await expectLater(ann.sync(), throwsA(isA<SteamKeyNeeded>()));
        await ann.sync(key: steamKey);
        expect(
          '${settings.choice<Object>('my_games.steam.ann')}',
          isNot(contains(steamKey)),
        );
      }
    });

    test('keeps nothing if it did not work', () async {
      steam.failure = SteamException.wrongKey;
      await expectLater(connect(link()), throwsA(SteamException.wrongKey));
      expect(link().last, isNull);
      expect(keys.saved, isNull);
    });

    test('is not for someone else on this device', () async {
      await connect(link());
      final ben = link(account: 'ben');
      expect(ben.last, isNull);
      await ben.connect(key: steamKey, profile: steamId);
      await expectLater(link().sync(), throwsA(isA<SteamKeyNeeded>()));
    });

    test('syncs by itself once a day, if the person wants that', () async {
      final ann = link();
      await connect(ann);
      now = now.add(const Duration(days: 2));
      expect(ann.isDue, isFalse);
      ann.isDaily = true;
      expect(ann.isDue, isTrue);
      await ann.sync();
      expect(ann.isDue, isFalse);
    });

    test('does not try again by itself right after a failure', () async {
      final ann = link()..isDaily = true;
      await connect(ann);
      now = now.add(const Duration(days: 2));
      steam.failure = SteamException.offline;
      await expectLater(ann.sync(), throwsA(SteamException.offline));
      expect(ann.isDue, isFalse);
      now = now.add(const Duration(days: 1));
      expect(ann.isDue, isTrue);
    });

    test('is still due after the daily look was cancelled', () async {
      final ann = link()..isDaily = true;
      await connect(ann);
      now = now.add(const Duration(days: 2));
      final hold = steam.hold = Completer();
      final asking = expectLater(ann.sync(), throwsA(isA<SteamCancelled>()));
      await pumpEventQueue();
      ann.cancel();
      hold.complete();
      await asking;
      expect(ann.isDue, isTrue);
    });

    test('keeps nothing once the person cancelled', () async {
      final ann = link();
      final hold = steam.hold = Completer();
      final asking = expectLater(connect(ann), throwsA(isA<SteamCancelled>()));
      await pumpEventQueue();
      ann.cancel();
      hold.complete();
      await asking;
      expect((keys.saved, ann.last), (null, null));

      // Also while the key is on its way into the key store.
      final saving = keys.hold = Completer();
      final keeping = expectLater(connect(ann), throwsA(isA<SteamCancelled>()));
      await pumpEventQueue();
      expect(await ann.disconnect(), isTrue);
      saving.complete();
      await keeping;
      expect((keys.saved, ann.last), (null, null));
    });

    test('disconnecting while Steam is asked leaves nothing behind', () async {
      final ann = link();
      await connect(ann);
      final hold = steam.hold = Completer();
      final asking = expectLater(
        ann.sync(key: steamKey),
        throwsA(isA<SteamCancelled>()),
      );
      await pumpEventQueue();
      await ann.disconnect();
      hold.complete();
      await asking;
      expect((keys.saved, ann.last), (null, null));
    });

    test('remembers which games are for several people', () async {
      final ann = link();
      await ann.findSeveral();
      expect(steam.askedAbout, isEmpty);
      steam
        ..several = {7}
        ..games = [
          const SharedGame('Hollow Hills', steamApp: 7),
          for (var at = 100; at < 250; at++) SharedGame('$at', steamApp: at),
        ];
      await connect(ann);
      steam.failure = SteamException.offline;
      await ann.findSeveral();
      expect(ann.forSeveral, isEmpty);
      steam.failure = null;
      steam.askedAbout.clear();
      await ann.findSeveral();
      expect([for (final part in steam.askedAbout) part.length], [100, 51]);
      expect(ann.forSeveral, {'hollowhills'});
      await link().findSeveral();
      expect(steam.askedAbout, hasLength(2));
      now = now.add(const Duration(days: 30));
      await ann.findSeveral();
      expect(steam.askedAbout, hasLength(4));
    });

    test('keeps no sign for someone who disconnected meanwhile', () async {
      final ann = link();
      await connect(ann);
      steam.several = {7};
      final hold = steam.hold = Completer();
      final finding = ann.findSeveral();
      await pumpEventQueue();
      await ann.disconnect();
      hold.complete();
      await finding;
      expect(ann.forSeveral, isEmpty);
      expect(settings.choice<String>('my_games.steam_several.ann'), isNull);
    });

    test('disconnecting forgets the key and the games', () async {
      final ann = link()..isDaily = true;
      await connect(ann);
      expect(await ann.disconnect(), isTrue);
      expect((keys.saved, ann.last, ann.isDaily), (null, null, false));

      await connect(ann);
      keys.isBroken = true;
      expect(await ann.disconnect(), isFalse);
      expect(ann.last, isNull);
    });
  });
}
