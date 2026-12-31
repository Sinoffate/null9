import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/one_origin.dart';

void main() {
  late HttpServer server;
  late OneOrigin origin;
  late FutureOr<void> Function(HttpRequest request) answer;
  final asked = <HttpRequest>[];

  setUp(() async {
    asked.clear();
    answer = (_) {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add(request);
      await answer(request);
      await request.response.close().catchError((_) => null);
    });
    origin = OneOrigin.unchecked(
      Uri.parse('http://127.0.0.1:${server.port}'),
      timeout: const Duration(milliseconds: 500),
    );
    addTearDown(() async {
      origin.close();
      await server.close(force: true);
    });
  });

  test('takes only HTTPS, a name and a port', () {
    OneOrigin(Uri.parse('https://requests.example.com')).close();
    OneOrigin(Uri.parse('https://requests.example.com:5055')).close();
    for (final wrong in [
      'http://requests.example.com',
      'https://ann:secret@requests.example.com',
      'https://requests.example.com/a',
      'https://requests.example.com?a',
      'https://requests.example.com#a',
      'https:',
      'requests.example.com',
    ]) {
      expect(() => OneOrigin(Uri.parse(wrong)), throwsArgumentError);
    }
  });

  test('encodes every character that has a meaning in an address', () async {
    await origin.send(
      'GET',
      ['a', 'b/c?d#e'],
      query: {'query': "Revenge (2026) & more: it's +1 é!*"},
    );
    expect(
      asked.single.uri.toString(),
      '/a/b%2Fc%3Fd%23e?query='
      'Revenge%20%282026%29%20%26%20more%3A%20it%27s%20%2B1%20%C3%A9%21%2A',
    );
    for (final wrong in ['..', '.', '']) {
      await expectLater(origin.send('GET', ['a', wrong]), throwsArgumentError);
    }
  });

  test('does not follow a redirect', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => other.close(force: true));
    var reached = false;
    other.listen((request) {
      reached = true;
      request.response.close();
    });
    answer = (request) {
      request.response.statusCode = 307;
      request.response.headers.set(
        'location',
        'http://127.0.0.1:${other.port}',
      );
    };
    final got = await origin.send('POST', ['a'], json: {'authToken': 'secret'});
    expect((got.status, reached), (307, false));
  });

  test('gives up on an answer that is too long or never ends', () async {
    answer = (request) => request.response.write('x' * 2000);
    await expectLater(
      origin.send('GET', ['a'], limit: 1000),
      throwsA(isA<OriginException>()),
    );
    answer = (request) async {
      for (var i = 0; i < 20; i++) {
        request.response.write('x');
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    };
    final waited = Stopwatch()..start();
    await expectLater(
      origin.send('GET', ['a']),
      throwsA(isA<OriginException>()),
    );
    expect(waited.elapsedMilliseconds, lessThan(1500));
  });

  test('says nothing about what went wrong', () async {
    await server.close(force: true);
    try {
      await origin.send('GET', ['a'], headers: {'X-Plex-Token': 'secret'});
      fail('It should not work');
    } on OriginException catch (error) {
      expect('$error', isNot(contains('127.0.0.1')));
    }
  });
}
