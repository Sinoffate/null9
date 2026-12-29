import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_key_link.dart';

const _key = 'correct horse battery';

void main() {
  test('accepts a secure address and trims what was pasted', () {
    final access = CallAccess.parse(
      server: ' wss://calls.example.org ',
      token: ' abc.def.ghi\n',
      testKey: _key,
    );
    expect(access.server, 'wss://calls.example.org');
    expect(access.token, 'abc.def.ghi');
    expect(access.testKey, _key);
  });

  for (final server in [
    'ws://localhost:7880',
    'ws://127.0.0.1:7880',
    'ws://[::1]:7880',
  ]) {
    test('allows an unprotected connection on this machine: $server', () {
      expect(
        CallAccess.parse(server: server, token: 'a', testKey: _key).server,
        server,
      );
    });
  }

  for (final server in [
    '',
    'calls.example.org',
    'https://calls.example.org',
    'ws://calls.example.org',
    'ws://127.0.0.1.example.org',
    'ws://localhost.example.org',
    'wss://',
    'wss://name:secret@calls.example.org',
  ]) {
    test('refuses the address "$server"', () {
      expect(
        () => CallAccess.parse(server: server, token: 'a', testKey: _key),
        throwsA(isA<CallAccessException>()),
      );
    });
  }

  test('refuses an empty token', () {
    expect(
      () => CallAccess.parse(
        server: 'wss://calls.example.org',
        token: '  ',
        testKey: _key,
      ),
      throwsA(isA<CallAccessException>()),
    );
  });

  // The kit keeps only the low byte of each character, so other letters would
  // quietly weaken the key.
  for (final key in ['', 'short', '                ', 'пароль-пароль-пароль']) {
    test('refuses the test key "$key"', () {
      expect(
        () => CallAccess.parse(
          server: 'wss://calls.example.org',
          token: 'a',
          testKey: key,
        ),
        throwsA(isA<CallAccessException>()),
      );
    });
  }

  test('never prints the token or the key', () {
    final text = CallAccess.parse(
      server: 'wss://calls.example.org',
      token: 'token-value',
      testKey: _key,
    ).toString();
    expect(text, isNot(contains('token-value')));
    expect(text, isNot(contains(_key)));
  });

  group('through a Null9 server', () {
    CallAccess access(String server, String token) => CallAccess.withCallKeys(
      server: server,
      token: token,
      keys: _NoChannel(),
    );

    test('has no test key, and knows who the token is for', () {
      // Its middle part is {"sub":"user:session"}.
      final one = access('wss://a.org', 'e30.eyJzdWIiOiJ1c2VyOnNlc3Npb24ifQ.x');
      expect(one.testKey, isNull);
      expect(one.identity, 'user:session');
    });

    for (final token in ['', 'a', 'a.b.c', 'e30.e30.x']) {
      test('refuses the broken token "$token"', () {
        expect(
          () => access('wss://a.org', token).identity,
          throwsA(isA<CallAccessException>()),
        );
      });
    }

    test('refuses an address that is not protected', () {
      expect(
        () => access('ws://a.org', 'a'),
        throwsA(isA<CallAccessException>()),
      );
    });

    test('checks the place for a share too', () async {
      Future<SharePlace?> ask(SharePlace? answer) => CallAccess.withCallKeys(
        server: 'wss://a.org',
        token: 'a',
        keys: _NoChannel(),
        askToShare: ({required withSound}) async => answer,
      ).askToShare!(withSound: false);
      const good = (server: 'wss://b.org', token: 'b');
      expect(await ask(good), good);
      expect(await ask(null), isNull);
      await expectLater(
        ask((server: 'ws://b.org', token: 'b')),
        throwsA(isA<CallAccessException>()),
      );
    });
  });
}

class _NoChannel extends Fake implements KeyChannel {}
