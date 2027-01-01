import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/debug_log/debug_log.dart';
import 'package:null9/debug_log/log_entry.dart';

import '../fake_live.dart';

const number = '6f1c2a34-0d5e-4b6f-8a7b-1c2d3e4f5a6b';

void main() {
  late List<String> lines;

  /// The entry without its time and without how long things took.
  String shown(LogEntry entry) => entry
      .write(DateTime.utc(2027))
      .trim()
      .substring(25)
      .replaceAll(RegExp(r'\d+ms'), '#ms');

  setUp(() {
    lines = [];
    debugLog.onAdd = (entry) => lines.add(shown(entry));
  });
  tearDown(() => debugLog.onAdd = null);

  group('a request', () {
    late HttpServer server;
    late HttpNull9Api api;
    late void Function(HttpResponse response) answer;

    setUp(() async {
      // The widget test below would have every request answered with 400.
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        await request.drain<void>();
        answer(request.response);
        await request.response.close();
      });
      api = HttpNull9Api(
        ServerAddress.parse('http://127.0.0.1:${server.port}'),
        timeout: const Duration(seconds: 2),
      )..token = 'secret-token';
    });
    tearDown(() => server.close(force: true));

    test('that failed leaves its route and number, and no id', () async {
      answer = (response) => response
        ..statusCode = 500
        ..headers.set('x-request-id', number)
        ..write('{"error":{"code":"internal","message":"private words"}}');
      await expectLater(
        api.search('a-server-id', 'private words'),
        throwsA(isA<ApiException>()),
      );
      expect(lines, [
        'request method=POST path=/servers/*/search status=500 took=#ms '
            'number=$number',
      ]);
    });

    test('takes no number that is something else', () async {
      answer = (response) => response
        ..statusCode = 404
        ..headers.set('x-request-id', 'private words')
        ..write('{"error":{"code":"not_found","message":"No"}}');
      await expectLater(api.me(), throwsA(isA<ApiException>()));
      expect(lines, ['request method=GET path=/me status=404 took=#ms']);
    });

    test('that worked leaves nothing', () async {
      answer = (response) => response.write('[]');
      await api.about();
      expect(lines, isEmpty);
    });

    test('without an answer says why', () async {
      await server.close(force: true);
      await expectLater(api.me(), throwsA(isA<ApiException>()));
      expect(
        lines.single,
        matches(
          r'^request method=GET path=/me took=#ms problem=noConnection '
          r'system_error=\d+$',
        ),
      );
    });
  });

  test('a path keeps only known words', () {
    String path(String text) => '${SafeText.path(text)}';
    expect(path('/channels/$number/messages?before=7'), '/channels/*/messages');
    expect(path('/invites/hunter'), '/invites/*');
  });

  testWidgets('a live connection says how it went', (tester) async {
    final server = FakeLive();
    final live = LiveUpdates(
      connect: server.connect,
      cursors: () => {},
      onUpdate: (_) {},
      onSignedOut: () {},
      onAccountDeleted: () {},
    )..start();
    await tester.pump();
    server.ready();
    await tester.pump();
    server.drop(1012);
    await tester.pump();
    live.stop();
    expect(lines, [
      'live connection opened took=#ms',
      'live connection lost was_open=yes code=1012 retry_in=#ms',
    ]);
  });
}
