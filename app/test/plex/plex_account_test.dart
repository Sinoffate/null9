import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/plex/plex_api.dart';
import 'package:null9/state/settings.dart';

import '../fake_secret_store.dart';
import '../fake_settings_store.dart';
import 'fake_plex.dart';

void main() {
  late FakePlex plex;
  late FakeSecretStore store;
  late Settings settings;
  final opened = <Uri>[];

  PlexAccount account() => PlexAccount(
    settings: settings,
    store: store,
    api: plex.api,
    pause: const Duration(milliseconds: 5),
    openPage: (page) async {
      opened.add(page);
      return true;
    },
  );

  setUp(() async {
    plex = await FakePlex.start();
    addTearDown(plex.stop);
    store = FakeSecretStore();
    settings = Settings(FakeSettingsStore());
    opened.clear();
  });

  Future<PlexAccount> signedIn() async {
    final mine = account();
    await mine.open('ann');
    plex.token = 'secret';
    await mine.signIn();
    return mine;
  }

  test('the person signs in on the page of Plex', () async {
    final mine = account();
    await mine.open('ann');
    final done = mine.signIn();
    expect(mine.isSigningIn, isTrue);
    while (plex.asked.length < 4) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(mine.isSignedIn, isFalse);
    expect(mine.page, opened.single);
    final page = opened.single;
    expect(
      (page.scheme, page.host, page.path),
      ('https', 'app.plex.tv', '/auth'),
    );
    expect(page.hasQuery, isFalse);
    final said = Uri.splitQueryString(page.fragment.substring(1));
    final id = plex.asked.first.clientId;
    expect(said, {
      'clientID': id,
      'code': 'a b&c',
      'context[device][product]': 'Null9',
    });

    plex.token = 'secret';
    await done;
    expect(
      (mine.tokenForSeerr, mine.page, mine.isKept),
      ('secret', null, true),
    );
    expect(mine.isSigningIn, isFalse);
    expect(plex.asked.first.line, 'POST /api/v2/pins?strong=true');
    expect(plex.asked.map((one) => one.clientId).toSet(), {id});
    // The settings are a plain file.
    expect(settings.choice<String>('plex.client'), id);
    expect(store.saved, contains('secret'));
  });

  test('stays signed in for the same Null9 account only', () async {
    await signedIn();
    final again = account();
    await again.open('bob');
    expect(again.isSignedIn, isFalse);
    await again.open('ann');
    expect(again.tokenForSeerr, 'secret');
    again.close();
    expect(again.tokenForSeerr, isNull);
    await again.signIn();
    expect(again.tokenForSeerr, isNull);
  });

  test('keeps the same name at Plex', () async {
    final mine = await signedIn();
    await mine.signOut();
    await mine.signIn();
    expect(plex.asked.map((one) => one.clientId).toSet(), hasLength(1));
  });

  test('goes on when the connection is lost for a moment', () async {
    plex.lost = 2;
    expect((await signedIn()).isSignedIn, isTrue);
  });

  test('ends when the code does, and says so', () async {
    final mine = account();
    await mine.open('ann');
    plex.pinStatus = 404;
    await expectLater(mine.signIn(), throwsA(isA<PlexException>()));
    expect((mine.isSigningIn, mine.page), (false, null));
    plex
      ..pinStatus = 200
      ..seconds = 1;
    await expectLater(mine.signIn(), throwsA(isA<PlexException>()));
  });

  test('refuses a token that could not be one', () async {
    final mine = account();
    await mine.open('ann');
    plex.token = 'a\r\nHost: evil.example';
    await expectLater(mine.signIn(), throwsA(isA<PlexException>()));
    expect(mine.isSignedIn, isFalse);
    expect(store.saved, isNull);
  });

  for (final (how, stop) in [
    ('cancelling', (PlexAccount mine) => mine.cancel()),
    ('signing out of Null9', (PlexAccount mine) => mine.close()),
  ]) {
    test('$how ends the wait, and a late sign-in counts for nothing', () async {
      final mine = account();
      await mine.open('ann');
      final done = mine.signIn();
      while (mine.page == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      stop(mine);
      plex.token = 'secret';
      await done;
      expect((mine.isSigningIn, mine.isSignedIn), (false, false));
      expect(store.saved, isNull);
    });
  }

  test('nothing stays when the person signs out during saving', () async {
    final mine = account();
    await mine.open('ann');
    plex.token = 'secret';
    final hold = store.hold = Completer<void>();
    final done = mine.signIn();
    while (!mine.isSignedIn) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await mine.signOut();
    hold.complete();
    await done;
    expect((mine.tokenForSeerr, store.saved), (null, null));
  });

  test('works without a key store until the app closes', () async {
    store.isBroken = true;
    final mine = await signedIn();
    expect((mine.tokenForSeerr, mine.isKept), ('secret', false));
    expect(await mine.signOut(), isTrue);
  });

  test('says when the key store does not let go of it', () async {
    final mine = await signedIn();
    store.isBroken = true;
    expect(await mine.signOut(), isFalse);
    expect(mine.isSignedIn, isFalse);
  });

  Map<String, Object?> listed(
    List<Object?> connections, {
    String provides = 'server',
    Object? token = 'for-films',
    bool isOwn = false,
  }) => {
    'name': 'Films',
    'provides': provides,
    'clientIdentifier': 'abc',
    'owned': isOwn,
    'accessToken': token,
    'connections': connections,
  };

  test('lists the servers of the account, with safe addresses only', () async {
    final mine = await signedIn();
    plex.resources = [
      listed([
        {'uri': 'https://films.plex.direct:32400', 'relay': false},
        {'uri': 'https://relay.plex.direct:8443', 'relay': true},
        {'uri': 'http://192.0.2.1:32400', 'relay': false},
        {'uri': 'https://a:b@films.example', 'relay': false},
        {'uri': 7},
        null,
      ]),
      listed([], provides: 'client,player'),
      {'name': 'Broken'},
      null,
    ];
    final server = (await mine.servers()).single;
    expect((server.id, server.name, server.isOwn), ('abc', 'Films', false));
    expect(server.token, 'for-films');
    expect(server.addresses, [Uri.parse('https://films.plex.direct:32400')]);
    expect(server.relays, [Uri.parse('https://relay.plex.direct:8443')]);
    expect(plex.asked.last.token, 'secret');
  });

  test('no server of others gets the token of the account', () async {
    final mine = await signedIn();
    plex.resources = [
      listed([], token: null),
      listed([], token: ''),
      // Plex should never do this.
      listed([], token: 'secret'),
      // Whoever runs this one is the person themselves.
      listed([], token: 'secret', isOwn: true),
    ];
    expect((await mine.servers()).single.isOwn, isTrue);
  });

  test('forgets a token that Plex no longer takes', () async {
    final mine = await signedIn();
    plex.resourcesStatus = 503;
    await expectLater(mine.servers(), throwsA(isA<PlexException>()));
    expect(mine.isSignedIn, isTrue);
    plex.resourcesStatus = 401;
    await expectLater(mine.servers(), throwsA(isA<PlexSignedOut>()));
    expect((mine.isSignedIn, store.saved), (false, null));
  });
}
