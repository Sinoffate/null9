import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/release_source.dart';

Map<String, Object?> _entry(
  String tag, {
  bool draft = false,
  bool prerelease = false,
  Object? body = '- A change.',
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'published_at': '2027-01-31T10:00:00Z',
  'body': body,
  'html_url': 'https://example.org/elsewhere',
};

void main() {
  late HttpServer server;
  late void Function(HttpRequest request) answer;
  var requests = <HttpRequest>[];

  setUp(() async {
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      requests.add(request);
      answer(request);
    });
  });
  tearDown(() => server.close(force: true));

  GitHubReleases source() => GitHubReleases.at(
    Uri.parse('http://127.0.0.1:${server.port}/releases'),
    timeout: const Duration(milliseconds: 500),
  );
  void answerWith(Object? json) => answer = (request) => request.response
    ..add(utf8.encode(jsonEncode(json)))
    ..close();
  Matcher failsWith(String text) => throwsA(
    isA<UpdateCheckException>().having(
      (error) => error.message,
      'message',
      contains(text),
    ),
  );

  test('gets updates from GitHub unless it was built for a trial', () {
    expect(testUpdates, isNull);
  });

  test('lists released versions, newest first', () async {
    answerWith([_entry('0.9.0'), _entry('0.10.0'), _entry('0.3.0')]);
    final releases = await source().fetch();
    expect(releases.map((release) => '${release.version}'), [
      '0.10.0',
      '0.9.0',
      '0.3.0',
    ]);
    expect(releases.first.label, '2027-01-31');
    expect(releases.first.notes.single.text, 'A change.');
  });

  test('ignores drafts, prereleases and odd entries', () async {
    answerWith([
      _entry('0.4.0', draft: true),
      _entry('0.5.0', prerelease: true),
      _entry('v0.6.0'),
      {'tag_name': 7},
      'text',
      _entry('0.3.0', body: null),
    ]);
    final releases = await source().fetch();
    expect(releases.single.version.toString(), '0.3.0');
    expect(releases.single.notes, isEmpty);
  });

  test('lists test versions only when asked', () async {
    answerWith([
      _entry('0.4.0-test.9', prerelease: true),
      _entry('0.4.0-test.10', prerelease: true),
      // Its name and GitHub's mark don't agree.
      _entry('0.4.0-test.11'),
      _entry('0.5.0', prerelease: true),
      _entry('0.3.0'),
    ]);
    Future<List<String>> versions({required bool withTests}) async => [
      for (final release in await source().fetch(withTests: withTests))
        '${release.version}',
    ];
    expect(await versions(withTests: false), ['0.3.0']);
    expect(await versions(withTests: true), [
      '0.4.0-test.10',
      '0.4.0-test.9',
      '0.3.0',
    ]);
  });

  test('drops invisible characters and cuts very long notes', () async {
    answerWith([
      _entry('0.4.0', body: '- a\u202Eb\u200Bc\u0007d\r\n- e'),
      _entry('0.3.0', body: 'x' * 50000),
    ]);
    final releases = await source().fetch();
    expect(releases.first.notes.map((note) => note.text), ['abcd', 'e']);
    expect(releases.last.notes.single.text, hasLength(20000));
  });

  test('says nothing about the person or their version', () async {
    answerWith([]);
    await source().fetch();
    final headers = <String>{};
    requests.single.headers.forEach((name, _) => headers.add(name));
    expect(headers, {'user-agent', 'accept', 'accept-encoding', 'host'});
    expect(requests.single.headers.value('user-agent'), 'Null9');
  });

  test('reads older pages only as far back as it is asked to', () async {
    // 45 versions, 0.45.0 to 0.1.0, ten to a page.
    answer = (request) {
      final page = int.parse(request.uri.queryParameters['page'] ?? '1');
      final newest = 45 - (page - 1) * 10;
      request.response
        ..write(
          jsonEncode([
            for (var minor = newest; minor > newest - 10 && minor > 0; minor--)
              _entry('0.$minor.0'),
          ]),
        )
        ..close();
    };
    expect(await source().fetch(), hasLength(10));
    expect(requests, hasLength(1));
    requests.clear();
    final releases = await source().fetch(downTo: const AppVersion(0, 20, 0));
    expect(releases, hasLength(30));
    expect(requests, hasLength(3));
    requests.clear();
    expect(
      await source().fetch(downTo: const AppVersion(0, 0, 1)),
      hasLength(45),
    );
    expect(requests, hasLength(5));
  });

  test('does not follow a redirect', () async {
    answer = (request) => request.response
      ..statusCode = HttpStatus.found
      ..headers.set('location', '/other')
      ..close();
    await expectLater(source().fetch(), failsWith('Could not check'));
    expect(requests, hasLength(1));
  });

  test('explains when GitHub limits checks', () async {
    answer = (request) => request.response
      ..statusCode = HttpStatus.forbidden
      ..close();
    await expectLater(source().fetch(), failsWith('Try again in an hour'));
  });

  test('refuses an answer that is too long, broken or not a list', () async {
    for (final body in ['"${'x' * (1024 * 1024)}"', '[{', '{}']) {
      answer = (request) => request.response
        ..write(body)
        ..close().ignore();
      await expectLater(source().fetch(), failsWith('Could not check'));
    }
  });

  test('gives up when no answer comes', () async {
    answer = (_) {};
    await expectLater(source().fetch(), failsWith('Could not check'));
  });
}
