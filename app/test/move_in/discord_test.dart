import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/move_in/discord.dart';
import 'package:null9/move_in/plan.dart';

import 'files.dart';

/// Made by hand from Discord's documentation, not read from Discord.
Json _template() => {
  'code': 'abc123',
  'name': 'Ours',
  'serialized_source_guild': {
    'name': 'Old home',
    'roles': [
      // View, send, connect, speak, and history, which Null9 has no match for.
      {'id': 0, 'name': '@everyone', 'permissions': '3214336', 'color': 0},
      {'id': 1, 'name': 'Helper', 'permissions': 2, 'color': 0},
      {'id': 2, 'name': 'Boss', 'permissions': '8', 'color': 0xffd24d},
    ],
    'channels': [
      {
        'id': 10,
        'type': 4,
        'name': 'Talk',
        'position': 1,
        'permission_overwrites': [
          {'id': 0, 'type': 0, 'allow': '0', 'deny': '1024'},
          {'id': 1, 'type': 0, 'allow': '1024', 'deny': '0'},
        ],
      },
      {
        'id': 11,
        'type': 2,
        'name': 'Second',
        'position': 1,
        'parent_id': 10,
        'user_limit': 5,
        'permission_overwrites': <Json>[],
      },
      {
        'id': 12,
        'type': 0,
        'name': 'first',
        'position': 0,
        'parent_id': 10,
        'topic': 'Hi\nthere',
        'nsfw': true,
        'rate_limit_per_user': 5,
        'permission_overwrites': [
          {'id': 1, 'type': 0, 'allow': '1024', 'deny': '0'},
          {'id': 0, 'type': 0, 'allow': '0', 'deny': '1024'},
        ],
      },
      {'id': 13, 'type': 0, 'name': 'loose', 'position': 0, 'parent_id': null},
      {'id': 14, 'type': 13, 'name': 'stage', 'position': 5, 'parent_id': null},
      {
        'id': 15,
        'type': 15,
        'name': 'forum',
        'position': 6,
        'parent_id': null,
        'permission_overwrites': [
          {'id': 99, 'type': 1, 'allow': '1024', 'deny': '0'},
        ],
      },
      {'id': 16, 'type': 14, 'name': 'directory', 'position': 7},
    ],
  },
};

void main() {
  test('takes a link to a template, or its code', () {
    for (final link in [
      'https://discord.new/abc123',
      ' discord.new/abc123/ ',
      'https://discord.com/template/abc123',
      'http://www.discord.com/template/abc123',
      'abc123',
    ]) {
      expect(templateCode(link), 'abc123');
    }
    for (final link in [
      '',
      'https://example.com/abc123',
      'https://discord.com/template/../users',
      'https://discord.gg/abc123',
      'abc123?x=1',
    ]) {
      expect(() => templateCode(link), throwsA(isA<MoveException>()));
    }
  });

  group('A template', () {
    final plan = planFromTemplate(_template());
    final [boss, helper] = plan.roles;
    MovedChannel channel(String name) => [
      ...plan.rows,
      for (final group in plan.groups) ...group.rows,
    ].whereType<MovedChannel>().firstWhere((one) => one.name == name);

    test('has its roles, the highest first, and everyone', () {
      expect(plan.name, 'Old home');
      expect([boss.name, helper.name], ['Boss', 'Helper']);
      expect(boss.color, '#ffd24d');
      expect(helper.color, isNull);
      expect(helper.permissions, {'kick_members'});
      expect(
        plan.everyone,
        containsAll(['view_channel', 'send_messages', 'connect', 'speak']),
      );
      expect(plan.everyone, isNot(contains('attach_files')));
      // Discord has nothing like it, so it is as on a new server.
      expect(plan.everyone, contains('poke'));
    });

    test('never copies administrator', () {
      expect(boss.permissions, isEmpty);
      expect(boss.wasAdministrator, isTrue);
      expect(helper.wasAdministrator, isFalse);
    });

    test('has its channels in order, in their groups', () {
      expect(
        [for (final one in plan.rows) (one as MovedChannel).name],
        ['loose', 'stage', 'forum'],
      );
      expect(
        [for (final one in plan.groups.single.rows) (one as MovedChannel).name],
        ['first', 'Second'],
      );
      expect(channel('first').topic, 'Hi there');
      expect(plan.notes.single, contains('directory'));
    });

    test('keeps who may see a group and what is in it', () {
      final access = plan.groups.single.access;
      expect(access.everyone.deny, {'view_channel'});
      expect(access.roles[helper]!.allow, {'view_channel'});
      expect(channel('first').access, isNull, reason: 'as its group');
      final own = channel('Second').access!;
      expect(own.everyone.isEmpty, isTrue, reason: 'open, unlike its group');
      expect(channel('loose').access, isNull);
    });

    test('says what is different', () {
      expect(channel('first').notes, hasLength(2));
      expect(channel('Second').notes.single, contains('5 people'));
      expect(channel('stage').access!.everyone.deny, {'speak'});
      expect(channel('forum').notes, hasLength(2));
      expect(channel('forum').access, isNull);
    });
  });

  test('lists what Null9 has no match for', () {
    final template = _template();
    final roles =
        (template['serialized_source_guild'] as Json)['roles'] as List;
    (roles[1] as Json)['permissions'] = '${(1 << 17) | (1 << 60) | 2}';
    expect(planFromTemplate(template).roles.last.unmatched, [
      'Mention Everyone',
      'Permission 60',
    ]);
  });

  test('lists those of channels and groups apart from what is different', () {
    final template = _template();
    final channels =
        (template['serialized_source_guild'] as Json)['channels'] as List;
    final talk = (channels.first as Json)['permission_overwrites'] as List;
    (talk.first as Json)['deny'] = '${(1 << 10) | (1 << 14) | (1 << 48)}';
    (talk.last as Json)['allow'] = '${(1 << 10) | (1 << 14)}';
    final group = planFromTemplate(template).groups.single;
    expect(group.unmatched, ['Embed Links', 'Set Voice Channel Status']);
    expect(group.notes, isEmpty);
  });

  test('refuses what is no template', () {
    for (final json in [
      null,
      <Json>[],
      <String, dynamic>{},
      {'serialized_source_guild': <String, dynamic>{}},
      {
        'serialized_source_guild': {
          'name': 'x',
          'roles': [
            {'id': 1, 'permissions': 'lots'},
          ],
          'channels': <Json>[],
        },
      },
      {
        'serialized_source_guild': {
          'name': 'x',
          'roles': <Json>[],
          'channels': [4],
        },
      },
    ]) {
      expect(() => planFromTemplate(json), throwsFormatException);
    }
  });

  group('Reading it', () {
    late HttpServer server;
    late void Function(HttpRequest) answer;
    HttpRequest? asked;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        asked = request;
        answer(request);
      });
    });
    tearDown(() => server.close(force: true));

    Future<MovePlan> read({Duration timeout = const Duration(seconds: 5)}) =>
        DiscordTemplates(
          server: Uri.parse('http://127.0.0.1:${server.port}'),
          timeout: timeout,
        ).read('abc123');

    void status(HttpRequest request, int status, [Object? body]) {
      request.response
        ..statusCode = status
        ..write(body == null ? '' : jsonEncode(body))
        ..close();
    }

    test('asks for the template, without signing in', () async {
      answer = (request) => status(request, 200, _template());
      expect((await read()).name, 'Old home');
      expect(asked!.uri.path, '/api/v10/guilds/templates/abc123');
      expect(asked!.headers['authorization'], isNull);
      expect(asked!.headers['cookie'], isNull);
    });

    test('says what went wrong', () async {
      Future<String> problem() async {
        try {
          await read(timeout: const Duration(milliseconds: 300));
        } on MoveException catch (problem) {
          return problem.message;
        }
        return 'none';
      }

      answer = (request) => status(request, 404);
      expect(await problem(), contains('no template'));
      answer = (request) => status(request, 429);
      expect(await problem(), contains('wait'));
      answer = (request) {
        request.response.headers.set('location', 'http://127.0.0.1:1/');
        status(request, 302);
      };
      expect(await problem(), contains('did not give out'));
      answer = (request) => status(request, 200, 'nothing');
      expect(await problem(), contains('unexpected'));
      answer = (request) {};
      expect(await problem(), 'Discord did not answer.');
    });

    test('stops at an answer that is far too large', () async {
      answer = (request) async {
        final part = List.filled(1024 * 1024, 0x20);
        try {
          for (var i = 0; i < 6; i++) {
            request.response.add(part);
            await request.response.flush();
          }
          await request.response.close();
        } on IOException {
          // The app has left.
        }
      };
      await expectLater(read(), throwsA(isA<MoveException>()));
    });
  });
}
