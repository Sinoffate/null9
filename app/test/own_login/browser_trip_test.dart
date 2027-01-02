import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/invites/invite_links.dart';
import 'package:null9/own_login/browser_trip.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/own_login/way_back.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import 'fake_login_browser.dart';

final _server = ServerAddress.parse('voice.example.org');
const _service = LoginService('login.example.org');
final _ticket = 'abcdefgh_-' * 4;

void main() {
  late FakeLoginBrowser browser;
  setUp(() => browser = FakeLoginBrowser());

  Future<BrowserTrip> start(
    String address, {
    void Function(String secretHash, WayBack back)? onBegin,
  }) => BrowserTrip.start(
    browser: browser.browser,
    server: _server,
    service: _service,
    begin: (secretHash, back) async {
      onBegin?.call(secretHash, back);
      return StartedLogin('a1', Uri.parse(address));
    },
  );

  test('only the secret of this app goes with the ticket', () async {
    String? sent;
    final trip = await start(
      'https://login.example.org/x',
      onBegin: (hash, _) => sent = hash,
    );
    expect(browser.opened, [Uri.parse('https://login.example.org/x')]);
    browser.comeBack('t1');
    final login = (await trip.back)!;
    final json = login.toJson();
    expect(json['attempt'], 'a1');
    expect(json['ticket'], 't1');
    final secret = json['secret']! as String;
    expect(secret, hasLength(43));
    expect(
      sent,
      base64Url
          .encode(sha256.convert(ascii.encode(secret)).bytes)
          .replaceAll('=', ''),
    );
    expect('$login', isNot(contains(secret)));
    expect(login.withoutTicket.toJson(), isNot(contains('ticket')));
    await pumpEventQueue();
    expect(browser.raised, 1);
    expect(browser.doors.single.isClosed, isTrue);
  });

  test('nothing but a safe address on the shown host opens', () async {
    for (final address in [
      'http://login.example.org/x',
      'file:///etc/passwd',
      'null9://login.example.org/x',
      'steam://login.example.org/x',
      'javascript:alert(1)',
      'https://login.example.org.evil.example/x',
      'https://evil.example/?https://login.example.org',
      'https://login.example.org@evil.example/x',
      'https://ann:pw@login.example.org/x',
      'https:/login.example.org/x',
      '//login.example.org/x',
    ]) {
      await expectLater(
        start(address),
        throwsA(
          isA<TripException>().having(
            (error) => error.problem,
            'problem',
            TripProblem.badAddress,
          ),
        ),
        reason: address,
      );
    }
    expect(browser.opened, isEmpty);
    expect(browser.doors.every((door) => door.isClosed), isTrue);
  });

  test('a host that would be shown as something else counts as none', () {
    String? read(Object? host) => HostInfo.read({
      'login_service': {'host': host, 'is_open': true},
    }).loginService?.host;
    expect(read('login.example.org'), 'login.example.org');
    expect(read('xn--lgin-5qa.example.org'), 'xn--lgin-5qa.example.org');
    for (final host in [
      'lögin.example.org',
      'login.example.org/evil',
      'login.example.org ',
      'a\u202eb.example',
      '',
      7,
      null,
    ]) {
      expect(read(host), isNull, reason: '$host');
    }
    expect(HostInfo.read({'login_service': null}).loginService, isNull);
    expect(HostInfo.read({'login_service': 'x'}).loginService, isNull);
  });

  test('without a browser the address is left to the person', () async {
    browser.isThere = false;
    final trip = await start('https://login.example.org/x');
    expect(trip.hasNoBrowser, isTrue);
    browser.isThere = true;
    await trip.open();
    expect(trip.hasNoBrowser, isFalse);
    trip.cancel();
    expect(await trip.back, isNull);
    expect(browser.doors.single.isClosed, isTrue);
    browser.comeBack();
    await pumpEventQueue();
    expect(browser.raised, 0);
  });

  testWidgets('it ends after ten minutes', (tester) async {
    final trip = await start('https://login.example.org/x');
    Object? end;
    unawaited(trip.back.then<void>((_) {}, onError: (Object e) => end = e));
    await tester.pump(const Duration(minutes: 9, seconds: 59));
    expect(end, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect((end! as TripException).problem, TripProblem.tooLate);
    expect(browser.doors.single.isClosed, isTrue);
  });

  group('the port on this computer', () {
    late Doorway door;
    late int port;
    setUp(() async {
      // Widget tests have a client that reaches nothing.
      HttpOverrides.global = null;
      door = await PortDoorway.open(_server);
      port = door.way.port!;
      addTearDown(door.close);
    });

    Future<(int, String, HttpHeaders)> ask(
      String path, {
      String method = 'GET',
      String? host,
    }) async {
      final client = HttpClient();
      try {
        final request = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:$port$path'),
        );
        request.followRedirects = false;
        if (host != null) request.headers.set('host', host);
        final answer = await request.close();
        return (
          answer.statusCode,
          await utf8.decodeStream(answer),
          answer.headers,
        );
      } finally {
        client.close(force: true);
      }
    }

    test('takes the ticket out of the address', () async {
      final (status, text, headers) = await ask('/?ticket=$_ticket');
      expect(status, 303);
      expect(headers.value('location'), '/done');
      expect(headers.value('cache-control'), 'no-store');
      expect(headers.value('referrer-policy'), 'no-referrer');
      expect(text, isNot(contains(_ticket)));
      expect(await door.ticket, _ticket);
      // The browser still gets its page after that.
      door.close();
      final (done, page, how) = await ask('/done');
      expect(done, 200);
      expect(page, contains('Go back to Null9'));
      expect(page, isNot(contains('<script')));
      expect(
        how.value('content-security-policy'),
        contains("default-src 'none'"),
      );
    });

    test('takes nothing else', () async {
      var hasOne = false;
      unawaited(door.ticket.then((_) => hasOne = true));
      for (final path in [
        '/',
        '/?ticket=short',
        '/?ticket=${_ticket}x%0d%0aA:b',
        '/other?ticket=$_ticket',
        '/favicon.ico',
      ]) {
        expect((await ask(path)).$1, 404, reason: path);
      }
      expect((await ask('/?ticket=$_ticket', method: 'POST')).$1, 404);
      expect((await ask('/?ticket=$_ticket', host: 'evil.example')).$1, 404);
      expect(hasOne, isFalse);
    });

    test('only this computer reaches it', () async {
      for (final network in await NetworkInterface.list()) {
        for (final address in network.addresses) {
          await expectLater(
            Socket.connect(address, port, timeout: const Duration(seconds: 1)),
            throwsA(isA<SocketException>()),
          );
        }
      }
    });

    test('is closed after a trip that was stopped', () async {
      door.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await expectLater(ask('/'), throwsA(isA<SocketException>()));
    });
  });

  test('the link on Android counts only for the right server', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final links = InviteLinks(
      Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = true,
    )..addListener(() => fail('It is not an invite.'));
    addTearDown(links.dispose);
    // Nobody waits for it.
    links.open('null9://voice.example.org/signed-in#$_ticket');
    final door = LinkDoorway(links, _server);
    addTearDown(door.close);
    expect(door.way.toJson(), 'android');
    String? found;
    unawaited(door.ticket.then((ticket) => found = ticket));
    for (final link in [
      'null9://other.example.org/signed-in#$_ticket',
      'null9://voice.example.org:8443/signed-in#$_ticket',
      'null9://voice.example.org/signed-in?ticket=$_ticket',
      'null9://voice.example.org/signed-in#short',
      'null9://ann@voice.example.org/signed-in#$_ticket',
      'null9://voice.example.org/signed-in#$_ticket\n',
      'https://voice.example.org/signed-in#$_ticket',
    ]) {
      links.open(link);
    }
    await pumpEventQueue();
    expect(found, isNull);
    links.open('null9://voice.example.org/signed-in#$_ticket');
    await pumpEventQueue();
    expect(found, _ticket);
  });
}
