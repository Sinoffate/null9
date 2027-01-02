import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/debug_log/debug_log.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/games_in_common/steam_link.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/game_settings/game_choices.dart';
import 'package:null9/game_settings/game_switcher.dart';
import 'package:null9/counters/kept_counters.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/start/start_choice.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/call_volumes.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/device_keys.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../direct/fake_direct.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../games_in_common/fake_steam.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../voice_input/fake_watcher.dart';

class _Log extends DebugLog {
  int cleared = 0;

  @override
  Future<void> clear() async => cleared++;
}

void main() {
  late _Log log;
  late FakeNull9Api api;
  late FakeSessionStore store;
  late AppModel app;
  late FakeLive live;
  late GameSwitcher games;
  late Hotkeys hotkeys;
  late Settings settings;
  late FakeSecretStore deviceKey;
  late FakeSecretStore steam;
  late FakeSteam steamApi;
  late FakeSecretStore list;
  late FakeSecretStore plexStore;
  final address = ServerAddress.parse('voice.example.org');

  setUp(() {
    api = FakeNull9Api();
    store = FakeSessionStore();
    live = FakeLive();
    settings = Settings(FakeSettingsStore());
    deviceKey = FakeSecretStore();
    steam = FakeSecretStore();
    list = FakeSecretStore();
    plexStore = FakeSecretStore();
    final voice = voiceFor(FakeCallService());
    games = GameSwitcher(
      settings,
      voice: voice,
      hotkeys: null,
      switchesKeys: true,
      findPrograms: () async => {5: '/games/train'},
    );
    app = AppModel(
      store: store,
      deviceKey: deviceKey,
      steamKey: steam,
      steam: steamApi = FakeSteam(),
      knownDevices: KnownDevices(list, shapesOf: (name) => {name}),
      voice: voice,
      hotkeys: hotkeys = Hotkeys(
        voice: voice,
        watchers: KeyWatchers(
          talk: FakeWatcher(),
          held: FakeHeldKeysWatcher(),
          hotkeys: FakeHotkeyWatcher(),
        ),
        save: (_) {},
      ),
      gameSwitcher: games,
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      plex: PlexAccount(
        settings: settings,
        store: plexStore,
        openPage: (_) async => true,
      ),
      log: log = _Log(),
    );
    addTearDown(() => app.dispose());
  });

  test('uses the settings of games only while someone is signed in', () async {
    settings
      ..isTestVersion = true
      ..triesLater = true;
    const train = Game.program('Tiny Trains', '/games/train');
    games
      ..isOn = true
      ..keep(const GameChoices(train, soundboards: 0, people: {'ben': 0.5}));
    await app.start();
    expect(games.playing, isNull);
    await app.signIn(address, username: 'ann', password: 'long enough');
    await pumpEventQueue();
    expect((games.playing, settings.soundboardVolume), (train, 0));
    await app.signOut();
    expect((games.playing, settings.soundboardVolume), (null, 1));
    expect(games.games.single.people, isNotEmpty);
  });

  test('the run timer closes when the person signs out', () async {
    await app.signIn(address, username: 'mika', password: 'a long password');
    app.openRun.open(Run(id: 'a', name: 'Lantern Road'));
    await app.signOut();
    expect(app.openRun.timer, isNull);
  });

  test('signing out deletes the debug log, but the server cannot', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    api.onSignedOut!(ApiProblem.signedOut);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(log.cleared, 0);

    await app.signIn(address, username: 'ann', password: 'long enough');
    await app.signOut();
    expect(log.cleared, 1);
  });

  test('asks to sign in the first time', () async {
    await app.start();
    expect(app.isStarting, isFalse);
    expect(app.session, isNull);
  });

  test('signs in and remembers it', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session!.account.displayName, 'Ann');
    expect(api.token, 'token-of-ann');
    expect(store.saved!.token, 'token-of-ann');
    expect(store.saved!.address, address);
  });

  test('keeps the counters of an account until it is deleted', () async {
    const deaths = Counter(id: 'd', name: 'Deaths', number: 4);
    const more = CounterHotkey('d', CounterStep.more);
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    // Without its key, the name would go at the next start.
    await hotkeys.change(
      hotkeys.choices.having(more, const Hotkey(HoldKey.f9)),
    );
    app.keptCounters!.keepName('netcode', deaths);
    await app.signOut();
    expect(app.keptCounters, isNull);
    expect(settings.nameOfCounter('d'), 'Deaths');
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.keptCounters!.nameOf('d'), 'Deaths');
    await app.session!.deleteAccount(const Password('long enough'));
    await pumpEventQueue();
    expect(settings.nameOfCounter('d'), isNull);
    expect(hotkeys.choices[more], isNull);
  });

  test('the session follows the switch for what is coming', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session!.triesNext, isFalse);
    settings.triesNext = true;
    expect(app.session!.triesNext, isFalse);
    settings.isTestVersion = true;
    expect(app.session!.triesNext, isTrue);
  });

  test('a sign-in to Plex belongs to one account here', () async {
    plexStore
      ..saved = jsonEncode({
        'owner': '$address ${FakeNull9Api.ann.id}',
        'token': 'secret',
      })
      ..wasSaved = true;
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    await pumpEventQueue();
    expect(app.plex!.tokenForSeerr, 'secret');

    // The server ended the session, so nothing is deleted.
    api.onSignedOut!(ApiProblem.signedOut);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect((app.plex!.tokenForSeerr, plexStore.wasSaved), (null, true));

    await app.signIn(address, username: 'ann', password: 'long enough');
    await pumpEventQueue();
    expect(app.plex!.tokenForSeerr, 'secret');
    await app.signOut();
    expect((app.plex!.tokenForSeerr, plexStore.saved), (null, null));
  });

  test('the session follows the switch for what comes later', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session!.triesLater, isFalse);
    settings.triesLater = true;
    expect(app.session!.triesLater, isFalse);
    settings.isTestVersion = true;
    expect(app.session!.triesLater, isTrue);
    expect(app.session!.triesNext, isFalse);
  });

  test('registers with an invite', () async {
    await app.start();
    await app.register(
      Invitation(address, 'c0de'),
      username: 'ann',
      password: 'long enough',
      displayName: 'Ann B',
    );
    expect(api.log, contains('register ann as Ann B with c0de'));
    expect(app.session, isNotNull);
  });

  test('opens a remembered session without asking', () async {
    store.saved = SavedSession(address, 'old-token', FakeNull9Api.ann);
    await app.start();
    expect(api.token, 'old-token');
    expect(app.session, isNotNull);
  });

  test('stays signed out when signing in fails', () async {
    await app.start();
    api.failure = ApiException.offline;
    await expectLater(
      app.signIn(address, username: 'ann', password: 'long enough'),
      throwsA(ApiException.offline),
    );
    expect(app.session, isNull);
    expect(store.saved, isNull);
  });

  test('signs out here even when the server is away', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    api.failure = ApiException.offline;
    await app.signOut();
    expect(app.session, isNull);
    expect(store.saved, isNull);
    expect(api.log.last, 'close');
  });

  test('says so when signing out leaves a working session behind', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    api.failure = ApiException.offline;
    store.isBroken = true;
    await app.signOut();
    expect(app.session, isNull);
    expect(app.notice, contains('could not be erased'));
  });

  test('signs out quietly when the server ended the session', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    store.isBroken = true;
    await app.signOut();
    expect(app.notice, isNull);
  });

  group('the key for Steam', () {
    Future<void> connect() async {
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      await app.session!.steam!.connect(key: steamKey, profile: steamId);
      expect(steam.saved, contains(steamKey));
    }

    test('goes when the person signs out', () async {
      await connect();
      await app.signOut();
      expect(steam.saved, isNull);
      expect(settings.choice<String>('my_games.steam.ann'), isNull);
      expect(app.notice, isNull);
    });

    test('is not kept if the person signs out while Steam is asked', () async {
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      final hold = steamApi.hold = Completer();
      final asking = expectLater(
        app.session!.steam!.connect(key: steamKey, profile: steamId),
        throwsA(isA<SteamCancelled>()),
      );
      await pumpEventQueue();
      await app.signOut();
      hold.complete();
      await asking;
      expect(steam.saved, isNull);
      expect(settings.choice<String>('my_games.steam.ann'), isNull);
    });

    test('is named when it could not be erased', () async {
      await connect();
      steam.isBroken = true;
      await app.signOut();
      expect(app.notice, contains('Your Steam key could not be erased'));
    });

    test('asks nothing of the key store without Steam', () async {
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      steam.isBroken = true;
      await app.signOut();
      expect(app.notice, isNull);
    });
  });

  group("this device's key", () {
    Future<void> signIn() =>
        app.signIn(address, username: 'ann', password: 'long enough');

    /// As the first call does.
    Future<void> makeKey([String accountId = 'ann']) =>
        DeviceKeys(deviceKey).of(address, accountId).save('the key');

    Future<String?> key([String accountId = 'ann']) =>
        DeviceKeys(deviceKey).of(address, accountId).load();

    test('goes when the person signs out', () async {
      await app.start();
      await signIn();
      await makeKey();
      await app.signOut();
      expect(deviceKey.saved, isNull);
      expect(deviceKey.wasSaved, isFalse);
    });

    test('also when the server is quicker to say so than to answer', () async {
      await app.start();
      await signIn();
      await makeKey();
      await pumpEventQueue();
      api.onSignOut = () {
        api.ended = ApiProblem.signedOut;
        live.drop(4001);
        return pumpEventQueue();
      };
      await app.signOut();
      expect(app.session, isNull);
      expect(app.notice, isNull);
      expect(deviceKey.saved, isNull);
    });

    test('stays when only the server ends the sign-in', () async {
      for (final code in [4001, 4002]) {
        await app.start();
        await signIn();
        await makeKey();
        await pumpEventQueue();
        api.ended = ApiProblem.signedOut;
        live.drop(code);
        await pumpEventQueue();
        api.ended = null;
        expect(app.session, isNull);
        expect(await key(), 'the key');
        await signIn();
        expect(await key(), 'the key');
      }
    });

    test('goes when the person deletes the account here', () async {
      await app.start();
      await signIn();
      await makeKey();
      await app.session!.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expect(app.session, isNull);
      expect(deviceKey.saved, isNull);
    });

    test("of another account is neither used nor deleted", () async {
      await makeKey('ben');
      await app.start();
      await signIn();
      expect(await key(), isNull);
      await makeKey();
      await app.signOut();
      expect(await key(), isNull);
      expect(await key('ben'), 'the key');
    });

    test(
      'is the one that goes, whatever the server calls the person',
      () async {
        await app.start();
        await signIn();
        await makeKey();
        await makeKey('ben');
        api.account = const Account(id: 'ben', username: 'b', displayName: 'B');
        app.session!.start();
        await pumpEventQueue();
        expect(app.session!.account.id, 'ben');
        await app.signOut();
        expect(await key(), isNull);
        expect(await key('ben'), 'the key');
      },
    );

    test('stays when the app starts again', () async {
      await makeKey();
      store.saved = SavedSession(address, 'old-token', FakeNull9Api.ann);
      await app.start();
      expect(await key(), 'the key');
    });

    test('is not left behind without a word', () async {
      await app.start();
      await signIn();
      await makeKey();
      deviceKey.isBroken = true;
      await app.signOut();
      expect(app.notice, contains('key could not be erased'));
    });
  });

  group('the list of verified people', () {
    Future<void> signIn() async {
      await app.signIn(address, username: 'ann', password: 'long enough');
      await pumpEventQueue();
    }

    Future<void> verifyBen() => app.knownDevices.verify(
      userId: 'ben',
      deviceKey: 'b',
      name: 'Ben',
      username: 'ben',
    );

    setUp(() async {
      await app.start();
      await signIn();
      await verifyBen();
    });

    test('goes when the person signs out', () async {
      await app.signOut();
      expect(list.saved, isNull);
      expect(app.notice, isNull);
    });

    test('also when the server is quicker to say so than to answer', () async {
      api.onSignOut = () {
        api.ended = ApiProblem.signedOut;
        live.drop(4001);
        return pumpEventQueue();
      };
      await app.signOut();
      expect(app.session, isNull);
      expect(list.saved, isNull);
    });

    test('of another account takes the key of that account with it', () async {
      final keys = DeviceKeys(deviceKey);
      await keys.of(address, 'ann').save('anns');
      await keys.of(address, 'ben').save('bens');
      api.ended = ApiProblem.signedOut;
      live.drop(4001);
      await pumpEventQueue();
      api.account = const Account(
        id: 'ben',
        username: 'ben',
        displayName: 'Ben',
        isAdmin: false,
      );
      await signIn();
      await app.knownDevices.deleteLeftBehind(
        app.knownDevices.leftBehind.single,
      );
      expect(await keys.of(address, 'ann').load(), isNull);
      expect(await keys.of(address, 'ben').load(), 'bens');
    });

    test('goes when the person deletes the account here', () async {
      await app.session!.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expect(app.session, isNull);
      expect(list.saved, isNull);
    });

    test('stays when the server ends the session', () async {
      api.ended = ApiProblem.signedOut;
      live.drop(4001);
      await pumpEventQueue();
      expect(app.session, isNull);
      await signIn();
      expect(app.knownDevices.verified, hasLength(1));
    });

    test('stays when only the server says the account is gone', () async {
      live.drop(4002);
      await pumpEventQueue();
      expect(list.saved, isNotNull);
      expect(app.notice, contains('keeps the list of people you verified'));
    });

    test('stays, unused, when the server gives another account', () async {
      api.account = const Account(id: 'zoe', username: 'z', displayName: 'Z');
      app.session!.start();
      await pumpEventQueue();
      expect(app.knownDevices.verified, isEmpty);
      expect(app.knownDevices.leftBehind.single.username, 'ann');
    });

    test('is not left behind without a word', () async {
      list.isBroken = true;
      await app.signOut();
      expect(app.notice, contains('people you verified could not be erased'));
    });
  });

  group('private messages on this device', () {
    late FakeDirect direct;
    late List<String> erased;
    late bool canErase;
    bool? wasClosed;

    setUp(() async {
      direct = FakeDirect();
      erased = [];
      canErase = true;
      settings
        ..isTestVersion = true
        ..triesNext = true;
      app = AppModel(
        store: store,
        deviceKey: deviceKey,
        knownDevices: KnownDevices(list, shapesOf: (name) => {name}),
        voice: voiceFor(FakeCallService()),
        makeApi: (_) => api,
        makeDirect: (_) => direct,
        eraseDirect: (server, accountId) async {
          wasClosed = direct.hasErased != null;
          erased.add('$accountId at $server');
          return canErase;
        },
        connectLive: (_, _) => live.connect(),
        settings: settings,
      );
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      await pumpEventQueue();
    });

    test('go when the person signs out', () async {
      expect(app.session!.direct, direct);
      await app.signOut();
      expect(direct.hasErased, isTrue);
      expect(erased, ['ann at $address']);
      expect(wasClosed, isTrue, reason: 'nobody may have the file open');
      expect(app.notice, isNull);
    });

    test('also when they were turned off, or never opened', () async {
      settings.triesNext = false;
      await app.signOut();
      expect(erased, ['ann at $address']);
    });

    test('go when the person deletes the account here', () async {
      await app.session!.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expect(erased, ['ann at $address']);
    });

    test('stay when only the server ends the sign-in', () async {
      for (final code in [4001, 4002]) {
        direct = FakeDirect();
        await app.signIn(address, username: 'ann', password: 'long enough');
        await pumpEventQueue();
        expect(app.session!.direct, direct);
        api.ended = ApiProblem.signedOut;
        live.drop(code);
        await pumpEventQueue();
        api.ended = null;
        expect(app.session, isNull);
        expect(direct.hasErased, isFalse);
        expect(erased, isEmpty);
      }
    });

    test(
      'are those of who signed in, whatever the server calls them',
      () async {
        api.account = const Account(id: 'ben', username: 'b', displayName: 'B');
        app.session!.start();
        await pumpEventQueue();
        expect(app.session!.account.id, 'ben');
        expect(app.session!.signedInId, 'ann');
        await app.signOut();
        expect(erased, ['ann at $address']);
      },
    );

    test('of another account go with its list of verified people', () async {
      await app.knownDevices.verify(
        userId: 'ben',
        deviceKey: 'b',
        name: 'Ben',
        username: 'ben',
      );
      api.ended = ApiProblem.signedOut;
      live.drop(4001);
      await pumpEventQueue();
      api.account = const Account(id: 'ben', username: 'b', displayName: 'B');
      await app.signIn(address, username: 'ben', password: 'long enough');
      await pumpEventQueue();
      await app.knownDevices.deleteLeftBehind(
        app.knownDevices.leftBehind.single,
      );
      expect(erased, ['ann at $address']);
    });

    test('go also when something else goes wrong meanwhile', () async {
      app = AppModel(
        store: store,
        voice: voiceFor(FakeCallService()),
        makeApi: (_) => api,
        gameSwitcher: _BrokenSwitcher(),
        eraseDirect: (server, accountId) async {
          erased.add('$accountId at $server');
          return true;
        },
        connectLive: (_, _) => live.connect(),
        settings: settings,
      );
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      await expectLater(app.signOut(), throwsStateError);
      expect(erased, ['ann at $address']);
      expect(store.saved, isNull);
    });

    test('do not stop the sign-out when they can not be deleted', () async {
      expect(app.session!.direct, direct);
      direct.closeFailure = const ApiException(ApiProblem.refused, 'No.');
      canErase = false;
      await DeviceKeys(deviceKey).of(address, 'ann').save('the key');
      await app.signOut();
      expect(app.notice, contains('private messages could not be deleted'));
      expect(deviceKey.saved, isNull);
      expect(store.saved, isNull);
    });

    test('do not stop the sign-out whatever goes wrong', () async {
      app = AppModel(
        store: store,
        deviceKey: deviceKey,
        voice: voiceFor(FakeCallService()),
        makeApi: (_) => api,
        makeDirect: (_) => direct,
        eraseDirect: (server, accountId) async {
          erased.add('$accountId at $server');
          throw const FileSystemException('No.');
        },
        connectLive: (_, _) => live.connect(),
        settings: settings,
      );
      await app.signIn(address, username: 'ann', password: 'long enough');
      await pumpEventQueue();
      expect(app.session!.direct, direct);
      direct.closeFailure = const SecretStoreException();
      await DeviceKeys(deviceKey).of(address, 'ann').save('the key');
      await app.signOut();
      expect(erased, ['ann at $address']);
      expect(app.notice, contains('private messages could not be deleted'));
      expect(deviceKey.saved, isNull);
      expect(store.saved, isNull);
    });
  });

  test('says why when the session has ended', () async {
    store.saved = SavedSession(address, 'old-token', FakeNull9Api.ann);
    api.failure = const ApiException(ApiProblem.signedOut, 'Signed out.');
    await app.start();
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(app.notice, contains('signed out'));
    expect(store.saved, isNull);
  });

  test('works without a key store, and says so', () async {
    store.isBroken = true;
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session, isNotNull);
    expect(app.notice, contains('sign in again'));
  });

  test('asks a server about itself without an account', () async {
    expect((await app.about(address)).youngestAge, 16);
    expect(api.log, ['about', 'close']);
  });

  group('deleting the account', () {
    late Session session;

    setUp(() async {
      settings
        ..setChoice('volume.ben', 0.5)
        ..setChoice('photos.clean', false);
      games.keep(
        const GameChoices(
          Game.program('Tiny Trains', '/games/train'),
          people: {'ben': 0.5},
        ),
      );
      await app.start();
      await app.signIn(address, username: 'ann', password: 'long enough');
      await pumpEventQueue();
      live.ready({'s1': 100});
      await pumpEventQueue();
      session = app.session!;
      session.timeline!.draft = 'half a tho';
    });

    void expectForgotten() {
      expect(app.session, isNull);
      expect(store.saved, isNull);
      expect(settings.choice<num>('volume.ben'), isNull);
      expect(games.games.single.people, isEmpty);
      expect(settings.choice<bool>('photos.clean'), isFalse);
    }

    test('forgets it on this device', () async {
      await session.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expect(api.log, contains('delete account with long enough'));
      expectForgotten();
      expect(app.notice, startsWith('Your account was deleted. Removing'));
    });

    test('says the same when the session ends before the answer', () async {
      api.onDeleteAccount = () => live.drop(4002);
      await session.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expectForgotten();
      expect(app.notice, startsWith('Your account was deleted. Removing'));
    });

    test('changes nothing after a wrong password', () async {
      const wrong = ApiException(ApiProblem.forbidden, 'Wrong.');
      api.failure = wrong;
      await expectLater(
        session.deleteAccount(const Password('nope')),
        throwsA(wrong),
      );
      expect(app.session, session);
      expect(store.saved, isNotNull);
      expect(settings.choice<num>('volume.ben'), 0.5);
    });

    test('is sure when only the answer got lost', () async {
      api
        ..failure = ApiException.offline
        ..holdDeletion = Completer()
        ..onDeleteAccount = () => live.drop(4002);
      final asked = session.deleteAccount(const Password('long enough'));
      await pumpEventQueue();
      expect(app.session, session, reason: 'the answer may still come');
      api.holdDeletion!.complete();
      await asked;
      await pumpEventQueue();
      expectForgotten();
      expect(app.notice, startsWith('Your account was deleted. Removing'));
    });

    test('does not claim that it failed when no answer came', () async {
      api.failure = ApiException.offline;
      await expectLater(
        session.deleteAccount(const Password('long enough')),
        throwsA(ApiException.offline),
      );
      expect(app.session, session);
      // The next connection is refused, because the account is gone.
      api.failure = null;
      api.ended = ApiProblem.signedOut;
      live.drop(4001);
      await pumpEventQueue();
      expect(app.session, isNull);
      expect(app.notice, perhapsDeleted);
    });

    test('on another device says why the session ended', () async {
      settings.setStartPlace(
        'ann',
        const StartPlace(
          joins: true,
          serverId: 's1',
          channelId: 'workshop',
          channelName: 'Workshop',
        ),
      );
      live.drop(4002);
      await pumpEventQueue();
      expectForgotten();
      expect(app.notice, 'This account was deleted.');
      expect(settings.startPlaceOf('ann'), isNull);
    });
  });
}

class _BrokenSwitcher extends Fake implements GameSwitcher {
  @override
  void open() {}

  @override
  void close() => throw StateError('broken');

  @override
  void dispose() {}
}
