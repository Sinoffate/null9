import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/requests/seerr_accounts.dart';
import 'package:null9/requests/seerr_address.dart';
import 'package:null9/requests/seerr_api.dart';
import 'package:null9/state/settings.dart';

import '../fake_secret_store.dart';
import '../fake_settings_store.dart';
import '../plex/fake_plex.dart';
import 'fake_seerr.dart';

const _there = 'https://requests.example.com';

Matcher _saying(String words) => throwsA(
  isA<SeerrProblem>().having((it) => it.message, 'message', contains(words)),
);

void main() {
  late FakePlex plexServer;
  late FakeSeerr seerr;
  late PlexAccount plex;
  late FakeSecretStore store;

  /// The addresses that something was made to talk to.
  late List<String> reached;

  SeerrAccounts make() => SeerrAccounts(
    plex: plex,
    store: store,
    makeApi: (address) {
      reached.add(address);
      return seerr.api;
    },
  );

  setUp(() async {
    plexServer = await FakePlex.start()
      ..token = 'secret';
    addTearDown(plexServer.stop);
    seerr = await FakeSeerr.start();
    addTearDown(seerr.stop);
    store = FakeSecretStore();
    reached = [];
    plex = PlexAccount(
      settings: Settings(FakeSettingsStore()),
      store: FakeSecretStore(),
      api: plexServer.api,
      pause: const Duration(milliseconds: 1),
      openPage: (_) async => true,
    );
    await plex.open('ann');
    await plex.signIn();
  });

  Future<SeerrAccounts> agreed() async {
    final accounts = make();
    await accounts.open('ann');
    await accounts.agree('s1', _there);
    return accounts;
  }

  Future<int> idOf(SeerrAccounts accounts, [String address = _there]) =>
      accounts.use('s1', address, (_, user) async => user.id);

  test('takes the same addresses as the server', () {
    for (final (typed, kept) in [
      ('https://requests.example.com', 'https://requests.example.com'),
      (' HTTPS://Requests.Example.com/ ', 'https://requests.example.com'),
      ('https://requests.example.com:443', 'https://requests.example.com'),
      (
        'https://requests.example.com:05055/',
        'https://requests.example.com:5055',
      ),
      ('https://192.0.2.7:5055', 'https://192.0.2.7:5055'),
      ('https://xn--bcher-kva.example', 'https://xn--bcher-kva.example'),
    ]) {
      expect(cleanSeerrAddress(typed), kept, reason: typed);
      expect(seerrAddressIn(kept), kept);
    }
    for (final typed in [
      '',
      'https://',
      'requests.example.com',
      'http://requests.example.com',
      'javascript:alert(1)',
      'https://requests.example.com/seerr',
      'https://requests.example.com//',
      'https://requests.example.com?a=b',
      'https://requests.example.com#a',
      'https://requests.example.com@evil.example',
      'https://ann:secret@requests.example.com',
      r'https://requests.example.com\@evil.example',
      'https://requests.example.com%2f.evil.example',
      'https://requests example.com',
      'https://requests.example.com\n.evil.example',
      'https://b\u00fccher.example',
      // A sign that small letters turn into a plain k.
      'https://\u212Aa.example',
      'https://requests..example.com',
      'https://requests.example.com.',
      'https://-a.example',
      'https://requests.example.com:',
      'https://requests.example.com:0',
      'https://requests.example.com:+80',
      'https://requests.example.com:65536',
      'https://requests.example.com:80:80',
      'https://requests.example.com:99999999999999999999',
      'https://[::1]',
      'https://${'a' * 64}.example',
      'https://${'a.' * 130}example',
    ]) {
      expect(cleanSeerrAddress(typed), isNull, reason: typed);
    }
    // A changed server could send it written in another way.
    expect(seerrAddressIn('https://Requests.example.com'), isNull);
    expect(seerrAddressIn(5), isNull);
  });

  test('sends nothing before the person agreed to that address', () async {
    final accounts = make();
    await accounts.open('ann');
    accounts.see('s1', _there);
    expect(accounts.hasAgreed('s1', _there), isFalse);
    await expectLater(idOf(accounts), throwsStateError);
    expect([...reached, ...seerr.asked], isEmpty);

    await accounts.agree('s1', _there);
    expect(seerr.asked, isEmpty);
    expect(await idOf(accounts), 7);
    expect(seerr.tokens, ['secret']);
    // Not for another server, and not for another address.
    expect(accounts.hasAgreed('s2', _there), isFalse);
    await expectLater(idOf(accounts, '$_there:8443'), throwsStateError);
    expect(reached, [_there]);
  });

  test('refuses to agree to an address that is not plain HTTPS', () async {
    final accounts = make();
    await accounts.open('ann');
    for (final bad in ['http://requests.example.com', '$_there/a']) {
      await accounts.agree('s1', bad);
      expect(accounts.hasAgreed('s1', bad), isFalse);
    }
    expect(reached, isEmpty);
  });

  test('another address ends it, also if the first one comes back', () async {
    final accounts = await agreed();
    await idOf(accounts);
    accounts.see('s1', _there);
    expect(accounts.hasAgreed('s1', _there), isTrue);
    accounts.see('s1', 'https://other.example.com');
    expect(accounts.hasAgreed('s1', 'https://other.example.com'), isFalse);
    accounts.see('s1', _there);
    expect(accounts.hasAgreed('s1', _there), isFalse);
    await pumpEventQueue();
    expect(store.saved, isNull);
    expect(seerr.tokens, hasLength(1));
  });

  test(
    'an address that changed while the app was closed ends it too',
    () async {
      await idOf(await agreed());
      final next = make();
      final opening = next.open('ann');
      next.see('s1', 'https://other.example.com');
      await opening;
      expect(next.hasAgreed('s1', _there), isFalse);
      await pumpEventQueue();
      expect(store.saved, isNull);
    },
  );

  test('an address that changes during the sign-in stops the token', () async {
    final accounts = await agreed();
    final signingIn = expectLater(idOf(accounts), throwsA(isA<SeerrProblem>()));
    accounts.see('s1', 'https://other.example.com');
    await signingIn;
    expect(seerr.tokens, isEmpty);
  });

  test('uses the kept session, for the same account only', () async {
    await idOf(await agreed());
    expect(jsonDecode(store.saved!), {
      'owner': 'ann',
      'servers': {
        's1': {'address': _there, 'session': 's%3A1'},
      },
    });
    // The Plex token has a place of its own.
    expect(store.saved, isNot(contains('secret')));

    final next = make();
    await next.open('ann');
    expect(await idOf(next), 7);
    expect(seerr.tokens, hasLength(1));

    final other = make();
    await other.open('bob');
    expect(other.hasAgreed('s1', _there), isFalse);
  });

  test('signs in again when the session ended', () async {
    final accounts = await agreed();
    await idOf(accounts);
    seerr.sessions.clear();
    final page = await accounts.use('s1', _there, (api, _) => api.search('a'));
    expect(page.titles, hasLength(3));
    expect(seerr.tokens, hasLength(2));
  });

  test('two at once sign in once', () async {
    final accounts = await agreed();
    expect(await Future.wait([idOf(accounts), idOf(accounts)]), [7, 7]);
    expect(seerr.tokens, hasLength(1));
  });

  test('signing out ends the session there and here', () async {
    final accounts = await agreed();
    await idOf(accounts);
    expect(await accounts.signOut(), isTrue);
    while (seerr.sessions.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect((store.saved, accounts.hasAgreed('s1', _there)), (null, false));
  });

  test('says when the key store does not erase it', () async {
    final accounts = await agreed();
    store.isBroken = true;
    expect(await accounts.signOut(), isFalse);
  });

  test('works without a key store', () async {
    store.isBroken = true;
    final accounts = await agreed();
    expect(await idOf(accounts), 7);
    expect(accounts.isKept, isFalse);
  });

  test('asks for Plex first', () async {
    await plex.signOut();
    final accounts = await agreed();
    await expectLater(idOf(accounts), throwsA(isA<SeerrNeedsPlex>()));
    expect(seerr.asked, isEmpty);
  });

  test('a token that Plex refuses too needs a new sign-in there', () async {
    final accounts = await agreed();
    seerr.signInStatus = 500;
    await expectLater(idOf(accounts), throwsA(isA<SeerrRefusedToken>()));
    expect(plex.isSignedIn, isTrue);
    plexServer.resourcesStatus = 401;
    await expectLater(idOf(accounts), throwsA(isA<SeerrNeedsPlex>()));
    expect(plex.isSignedIn, isFalse);
  });

  test('says why it does not let someone in', () async {
    final accounts = await agreed();
    seerr.users.clear();
    await expectLater(idOf(accounts), _saying('does not let your Plex'));
    seerr.tokens.clear();
    seerr.mediaServerType = 2;
    await expectLater(idOf(accounts), _saying('does not work with Plex'));
    seerr.mediaServerType = 4;
    await expectLater(idOf(accounts), _saying('not set up yet'));
    expect(seerr.tokens, isEmpty);
  });

  test('follows no redirect', () async {
    final elsewhere = await FakeSeerr.start();
    addTearDown(elsewhere.stop);
    final accounts = await agreed();
    await idOf(accounts);
    seerr.redirect = Uri.parse('http://127.0.0.1:${elsewhere.port}/');
    await expectLater(
      accounts.use('s1', _there, (api, _) => api.search('a')),
      _saying('does not understand'),
    );
    accounts.startOver('s1');
    await expectLater(idOf(accounts), _saying('does not understand'));
    expect(elsewhere.asked, isEmpty);
  });

  test('sends back the value against forged requests', () async {
    seerr.checksForgery = true;
    final accounts = await agreed();
    final isApproved = await accounts.use(
      's1',
      _there,
      (api, _) => api.ask(const MediaTitle(isFilm: true, id: 1, name: 'A')),
    );
    expect(isApproved, isFalse);
    expect(seerr.requests, hasLength(1));
  });

  group('signed in', () {
    late SeerrApi api;
    late SeerrUser user;

    setUp(() async {
      api = seerr.api;
      user = await api.signIn('secret');
      seerr.asked.clear();
    });

    test('finds films and series, also with brackets', () async {
      final page = await api.search("It's a (Film) + more: 100%");
      expect(
        seerr.asked.single,
        'GET /api/v1/search?query=It%27s%20a%20%28Film%29%20%2B%20more%3A%20100%25&page=1',
      );
      expect(
        [for (final it in page.titles) (it.isFilm, it.id, it.name, it.year)],
        [
          (true, 1, 'A Film', '2026'),
          (false, 2, 'A Series', '2020'),
          (true, 4, 'Here Already', ''),
        ],
      );
      expect(
        [for (final it in page.titles) it.stock],
        [Stock.none, Stock.partly, Stock.there],
      );
      expect(page.titles.first.poster, 'film.jpg');
      expect(page.hasMore, isFalse);
    });

    test('takes nothing on trust', () async {
      seerr.found = [
        null,
        'text',
        {'id': 'x', 'mediaType': 'movie', 'title': 'No number'},
        {'id': -1, 'mediaType': 'movie', 'title': 'Not one either'},
        {
          'id': 5,
          'mediaType': 'movie',
          'title': 'a\u202Eb\nc${'d' * 500}',
          'overview': ['no text'],
          'releaseDate': 7,
          'posterPath': '/../../api/v1/auth/logout',
          'mediaInfo': 'none',
        },
      ];
      final title = (await api.search('a')).titles.single;
      expect(title.name, startsWith('a b c'));
      expect(title.name.length, 201);
      expect((title.about, title.year, title.poster), ('', '', null));
    });

    test('knows which seasons are left', () async {
      expect(
        [for (final it in await api.seasons(2)) (it.number, it.stock)],
        [
          (1, Stock.there),
          (2, Stock.asked),
          // Someone declined that request.
          (3, Stock.none),
          (4, Stock.none),
        ],
      );
    });

    test('asks, lists and takes back', () async {
      const series = MediaTitle(isFilm: false, id: 2, name: 'B');
      expect(await api.ask(series, seasons: [3, 4]), isFalse);
      expect(
        seerr.asked.single,
        'POST /api/v1/request {"mediaType":"tv","mediaId":2,"seasons":[3,4]}',
      );
      seerr.approves = true;
      expect(
        await api.ask(const MediaTitle(isFilm: true, id: 1, name: 'A')),
        isTrue,
      );
      final page = await api.requests(user);
      expect(seerr.asked.last, contains('requestedBy=7'));
      expect(page.total, 2);
      expect(
        [
          for (final it in page.requests)
            (it.isFilm, it.titleId, '${it.seasons}', it.progress),
        ],
        [
          (true, 1, '[]', Progress.coming),
          (false, 2, '[3, 4]', Progress.waiting),
        ],
      );
      await api.takeBack(page.requests.last);
      expect(seerr.requests, hasLength(1));
      await expectLater(
        api.takeBack(page.requests.first),
        _saying('Someone has decided'),
      );
    });

    test('says why it was not taken', () async {
      const film = MediaTitle(isFilm: true, id: 1, name: 'A');
      for (final (refusal, words) in [
        ((403, 'Movie Quota exceeded.'), 'as many films as you can'),
        ((403, 'This media is blocklisted.'), 'blocked this title'),
        ((403, 'You do not have permission.'), 'does not let you ask'),
        ((409, 'Request for this media already exists.'), 'already'),
        ((202, 'No seasons available to request'), 'already'),
        ((500, 'secret details'), '(500)'),
      ]) {
        seerr.refusal = refusal;
        await expectLater(api.ask(film), _saying(words));
      }
    });
  });
}
