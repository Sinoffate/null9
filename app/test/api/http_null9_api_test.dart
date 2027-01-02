import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/games_in_common/models.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/free_times/free_times.dart';
import 'package:null9/game_votes/game_vote.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/predictions/prediction.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/timer/call_timer.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/teams/team_models.dart';
import 'package:null9/two_factor/models.dart';

import 'package:null9/ai/ai_machine.dart';
import 'package:null9/ai/models.dart';

import '../health/health_samples.dart';
import '../predictions/samples.dart';

const _message = {
  'id': 'm1',
  'channel_id': 'c1',
  'seq': 7,
  'author_id': 'u1',
  'author_username': 'ann',
  'author_name': 'Ann',
  'thread_root_id': null,
  'body': 'Hello',
  'nonce': 'n1',
  'created_at': '2026-12-26T10:00:00Z',
  'edited_at': null,
  'deleted': false,
  'reactions': [
    {
      'emoji': '👍',
      'count': 12,
      'mine': true,
      'people': [
        {'user_id': 'u1', 'name': 'Ann'},
      ],
    },
  ],
  'files': [
    {'id': 'f1', 'name': 'notes.txt', 'size': 5},
  ],
  'reply_count': 2,
  'last_reply_at': '2026-12-26T11:00:00Z',
  'last_reply_by': 'u2',
};

/// Talks to a real HTTP server on this machine.
void main() {
  late HttpServer server;
  late HttpNull9Api api;
  late Future<void> Function(HttpRequest request, Object? body) answer;
  final requests = <(String, String, Object?, String?)>[];

  Future<void> reply(HttpRequest request, int status, [Object? body]) async {
    request.response.statusCode = status;
    if (body != null) request.response.write(jsonEncode(body));
    await request.response.close();
  }

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final Object? body;
      if (request.uri.path.endsWith('/me/picture') ||
          request.uri.path.endsWith('/me/join-sound') ||
          request.uri.path.endsWith('/me/banner') ||
          request.uri.path.endsWith('/themes') ||
          request.uri.path.endsWith('/sound-packs')) {
        body = await request.expand((part) => part).toList();
      } else {
        final text = await utf8.decodeStream(request);
        body = text.isEmpty ? null : jsonDecode(text);
      }
      requests.add((
        request.method,
        '${request.uri}',
        body,
        request.headers.value('authorization'),
      ));
      await answer(request, body);
    });
    api = HttpNull9Api(
      ServerAddress.parse('http://127.0.0.1:${server.port}'),
      timeout: const Duration(milliseconds: 500),
    );
  });
  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  /// Uploads are not JSON, so these tests have their own server.
  Future<HttpNull9Api> serve(
    Future<void> Function(HttpRequest request) handle,
  ) async {
    final uploads = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => uploads.close(force: true));
    uploads.listen((request) async {
      try {
        await handle(request);
      } on HttpException {
        // The app stopped the upload.
      }
    });
    final uploader = HttpNull9Api(
      ServerAddress.parse('http://127.0.0.1:${uploads.port}'),
      timeout: const Duration(milliseconds: 500),
    )..token = 'secret';
    addTearDown(uploader.close);
    return uploader;
  }

  test('works with the counters of a channel', () async {
    const deaths = {
      'id': 'd',
      'name': 'Deaths',
      'number': 5,
      'changed_by': 'u1',
      'changed_by_name': 'Ann',
      'can_undo': true,
    };
    const expected = Counter(
      id: 'd',
      name: 'Deaths',
      number: 5,
      changedBy: 'u1',
      changedByName: 'Ann',
      canUndo: true,
    );
    answer = (request, _) => reply(request, 200, {
      'counters': [deaths],
    });
    expect(await api.counters('c1'), [expected]);
    expect(requests.last.$2, endsWith('/channels/c1/counters'));

    answer = (request, _) => reply(request, 201, deaths);
    expect(await api.addCounter('c1', name: 'Deaths', number: 5), expected);
    expect(requests.last.$1, 'POST');
    expect(requests.last.$2, endsWith('/channels/c1/counters'));
    expect(requests.last.$3, {'name': 'Deaths', 'number': 5});

    answer = (request, _) => reply(request, 200, deaths);
    await api.count('d', CounterStep.more);
    expect(requests.last.$2, endsWith('/counters/d/count'));
    expect(requests.last.$3, {'step': 'more'});

    await api.changeCounter('d', number: 9);
    expect(requests.last.$1, 'PATCH');
    expect(requests.last.$2, endsWith('/counters/d'));
    expect(requests.last.$3, {'number': 9});

    answer = (request, _) => reply(request, 204);
    await api.removeCounter('d');
    expect(requests.last.$1, 'DELETE');
    expect(requests.last.$2, endsWith('/counters/d'));
  });

  test('keeps in mind that a server has counters', () {
    const server = ServerDetails(id: 's', name: 'S', hasCounters: true);
    expect(server.withChannels(const []).hasCounters, isTrue);
    expect(server.inParts.hasCounters, isTrue);
  });

  test('undoing a counter that was just added leaves none', () async {
    answer = (request, _) async {
      request.response.write('null');
      await request.response.close();
    };
    await api.count('d', CounterStep.undo);
    expect(requests.last.$3, {'step': 'undo'});
  });

  test('puts a counter on a stream, and takes it off', () async {
    final stream = {..._message, 'is_stream': true};
    answer = (request, _) => reply(request, 200, {
      ...stream,
      'stream_counter': {'counter_id': 'd', 'corner': 'bottom_left'},
    });
    final shown = await api.showCounter('m1', 'd', CounterCorner.bottomLeft);
    expect(requests.last.$1, 'PUT');
    expect(requests.last.$2, endsWith('/streams/m1/counter'));
    expect(requests.last.$3, {'counter_id': 'd', 'corner': 'bottom_left'});
    const expected = StreamCounter('d', CounterCorner.bottomLeft);
    expect(shown.streamCounter, expected);
    final reply1 = Message.fromJson({
      ...stream,
      'id': 'm2',
      'thread_root_id': 'm1',
      'created_at': '2027-01-01T00:00:00Z',
    });
    expect(shown.withReply(reply1).streamCounter, expected);

    answer = (request, _) => reply(request, 200, stream);
    expect((await api.hideCounter('m1')).streamCounter, isNull);
    expect(requests.last.$1, 'DELETE');
  });

  test('puts a counter in a corner it does not know at the top left', () {
    final message = Message.fromJson({
      ..._message,
      'stream_counter': {'counter_id': 'd', 'corner': 'middle'},
    });
    expect(message.streamCounter!.corner, CounterCorner.topLeft);
  });

  test('moves in to a new server or to one that is there', () async {
    api.token = 'secret';
    const everything = {
      'from': 'discord',
      'roles': [
        {'name': 'Mods'},
      ],
    };
    answer = (request, _) => request.uri.path.endsWith('/move-in')
        ? reply(request, 201, {
            'roles': ['r1'],
          })
        : reply(request, 201, {'id': 's1', 'name': 'Ours', 'seq': 0});
    await api.createServer('Ours', moveIn: everything);
    await api.createServer('Ours');
    expect(await api.moveIn('s1', everything), ['r1']);
    expect(
      [
        for (final (method, path, body, _) in requests) [method, path, body],
      ],
      [
        [
          'POST',
          '/api/v1/servers',
          {'name': 'Ours', 'move_in': everything},
        ],
        [
          'POST',
          '/api/v1/servers',
          {'name': 'Ours'},
        ],
        ['POST', '/api/v1/servers/s1/move-in', everything],
      ],
    );
  });

  test('lists, starts and ends streams', () async {
    final message = {..._message, 'is_stream': true};
    answer = (request, _) => reply(request, 200, {
      'running': [message],
      'ended': [
        {...message, 'id': 'm0', 'stream_ended_at': '2026-12-26T11:00:00Z'},
      ],
      'has_more': true,
    });
    final list = await api.streams('s1', before: 7);
    expect(requests.last.$2, endsWith('/servers/s1/streams?before=7'));
    expect(list.running.single.isStream, isTrue);
    expect(list.running.single.streamEndedAt, isNull);
    expect(list.ended.single.streamEndedAt, isNotNull);
    expect(list.hasMore, isTrue);

    answer = (request, _) => reply(request, 201, {
      ...message,
      'server_key': base64Encode([9]),
    });
    final started = await api.startStream('c1', title: 'Hills', nonce: 'n');
    expect(requests.last.$2, endsWith('/channels/c1/streams'));
    expect(requests.last.$3, {'title': 'Hills', 'nonce': 'n'});
    await api.startStream('c1', title: '', nonce: 'n', tellFollowers: true);
    expect(requests.last.$3, {
      'title': '',
      'nonce': 'n',
      'tell_followers': true,
    });
    await api.startStream('c1', title: '', nonce: 'n', isPlanned: false);
    expect(requests.last.$3, {'title': '', 'nonce': 'n', 'is_planned': false});
    expect(started.serverKey, [9]);

    answer = (request, _) => reply(request, 204);
    await api.endStream('m1');
    expect(requests.last.$2, endsWith('/streams/m1/end'));
  });

  test('follows the streams of a person', () async {
    answer = (request, _) => reply(request, 204);
    await api.followStreams('u1', true);
    expect(requests.last.$1, 'PUT');
    expect(requests.last.$2, endsWith('/me/stream-follows/u1'));
    await api.followStreams('u1', false);
    expect(requests.last.$1, 'DELETE');
  });

  test('asks for sound beside a share only when it is wanted', () async {
    answer = (request, _) =>
        reply(request, 200, {'url': 'wss://call.example', 'token': 't'});
    await api.shareInCall('c1');
    expect(requests.last.$2, endsWith('/channels/c1/share'));
    await api.shareInCall('c1', withSound: true);
    expect(requests.last.$2, endsWith('/channels/c1/share?sound=true'));
  });

  group('uploading', () {
    test('reads who can see a channel', () async {
      answer = (request, _) => reply(request, 200, ['u1', 'u2']);
      expect(await api.viewers('c1'), {'u1', 'u2'});
      expect(requests.single.$2, contains('/channels/c1/people'));
      answer = (request, _) => reply(request, 200, {'ids': 1});
      await expectLater(api.viewers('c1'), throwsA(ApiException.notNull9));
    });

    test('announces a file, sends it, and can take it back', () async {
      answer = (request, _) => reply(request, 201, {'id': 'f1'});
      expect(await api.announceFile('c1', name: 'a.txt', size: 3), 'f1');
      expect(requests.single.$2, '/api/v1/channels/c1/files');
      expect(requests.single.$3, {'name': 'a.txt', 'size': 3});
      await api.announceFile(
        'c1',
        name: 'a.png',
        size: 3,
        spoiler: (width: 4, height: 2),
      );
      expect(requests.last.$3, {
        'name': 'a.png',
        'size': 3,
        'spoiler': {'width': 4, 'height': 2},
      });
      answer = (request, _) => reply(request, 204);
      await api.cancelFile('f1');
      expect(
        (requests.last.$1, requests.last.$2),
        ('DELETE', '/api/v1/files/f1'),
      );

      final got = <int>[];
      final seen = <Object?>[];
      final uploader = await serve((request) async {
        seen.addAll([
          request.method,
          request.uri.path,
          request.contentLength,
          request.headers.value('authorization'),
        ]);
        await request.forEach(got.addAll);
        await reply(request, 204);
      });
      await uploader.uploadFile(
        'f1',
        3,
        Stream.fromIterable([
          [0, 255],
          [7],
        ]),
      );
      expect(got, [0, 255, 7]);
      expect(seen, ['PUT', '/api/v1/files/f1/content', 3, 'Bearer secret']);
    });

    test('moves the parts of the locked backup', () async {
      final asked = <String>[];
      final got = <int>[];
      final server = await serve((request) async {
        asked.add('${request.method} ${request.uri.path}');
        await request.forEach(got.addAll);
        if (request.method == 'PUT') return reply(request, 204);
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      await server.uploadBackupPart('p1', 2, Stream.value([8, 9]));
      expect(got, [8, 9]);
      final folder = Directory.systemTemp.createTempSync('null9');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/part');
      await server.downloadBackupPart('p1', file, size: 3);
      expect(file.readAsBytesSync(), [1, 2, 3]);
      await expectLater(
        server.downloadBackupPart('p1', file, size: 2),
        throwsA(isA<ApiException>()),
      );
      const path = '/api/v1/me/direct/backup/parts/p1/content';
      expect(asked, ['PUT $path', 'GET $path', 'GET $path']);
    });

    test('sends a message with files', () async {
      answer = (request, _) => reply(request, 201, _message);
      await api.send('c1', body: '', nonce: 'n1', fileIds: ['f1']);
      expect(requests.single.$3, {
        'body': '',
        'nonce': 'n1',
        'file_ids': ['f1'],
      });
    });

    test('may take long, but not stand still', () async {
      final uploader = await serve((request) async {
        await request.drain<void>();
        await reply(request, 204);
      });
      await uploader.uploadFile(
        'f1',
        4,
        Stream.periodic(const Duration(milliseconds: 200), (_) => [1]).take(4),
      );

      final never = StreamController<List<int>>();
      never.add([1]);
      await expectLater(
        uploader.uploadFile('f1', 2, never.stream),
        throwsA(ApiException.offline),
      );
    });

    test('says why the server refused, and what went wrong here', () async {
      final uploader = await serve((request) async {
        await request.drain<void>();
        await reply(request, 400, {
          'error': {'code': 'invalid', 'message': 'Wrong size.'},
        });
      });
      await expectLater(
        uploader.uploadFile('f1', 1, Stream.value([1])),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Wrong size.',
          ),
        ),
      );
      await expectLater(
        uploader.uploadFile(
          'f1',
          1,
          Stream.error(const FileSystemException('gone')),
        ),
        throwsA(isA<FileSystemException>()),
      );
      for (final content in [
        [1],
        [1, 2, 3],
      ]) {
        await expectLater(
          uploader.uploadFile('f1', 2, Stream.value(content)),
          throwsA(isA<FileSystemException>()),
          reason: 'the file changed since it was picked',
        );
      }
    });
  });

  group('testing the upload', () {
    test('sends the filler to the own server, and nothing else', () async {
      final got = <int>[];
      final headers = <String>{};
      final tested = await serve((request) async {
        expect(request.method, 'POST');
        expect('${request.uri}', '/api/v1/me/upload-test');
        request.headers.forEach((name, _) => headers.add(name));
        got.addAll(await request.expand((part) => part).toList());
        await reply(request, 204);
      });
      final never = Completer<void>().future;
      await tested.testUpload(3, Stream.value([9, 0, 7]), stopped: never);
      expect(got, [9, 0, 7]);
      expect(headers, {
        'user-agent',
        'accept-encoding',
        'authorization',
        'content-type',
        'content-length',
        'host',
      });
    });

    test('ends the request when it is stopped', () async {
      final isCutOff = Completer<void>();
      final started = Completer<void>();
      final tested = await serve((request) async {
        try {
          await for (final _ in request) {
            if (!started.isCompleted) started.complete();
          }
        } on HttpException {
          isCutOff.complete();
        }
      });
      final content = StreamController<List<int>>();
      content.add(List.filled(20000, 1));
      final stop = Completer<void>();
      final sending = expectLater(
        tested.testUpload(100000, content.stream, stopped: stop.future),
        throwsA(ApiException.offline),
      );
      await started.future;
      stop.complete();
      await sending;
      await isCutOff.future;
    });
  });

  test('reacts, and lists everyone who did', () async {
    answer = (request, _) => reply(request, 200, _message);
    final message = await api.react('m1', '👍', reacted: true);
    expect(requests.single.$1, 'PUT');
    expect(requests.single.$2, '/api/v1/messages/m1/reactions');
    expect(requests.single.$3, {'emoji': '👍', 'reacted': true});
    final [reaction] = message.reactions;
    expect((reaction.emoji, reaction.count, reaction.mine), ('👍', 12, true));
    expect(reaction.people, [(id: 'u1', name: 'Ann')]);

    await api.react('m1', '👍', reacted: false, userId: 'u2');
    expect(requests.last.$3, {
      'emoji': '👍',
      'reacted': false,
      'user_id': 'u2',
    });
    answer = (request, _) => reply(request, 200, _message['reactions']);
    expect((await api.reactions('m1')).single.count, 12);
  });

  test('pins, unpins and lists the pins of a channel', () async {
    answer = (request, _) => reply(request, 200, {..._message, 'pinned': true});
    expect((await api.pin('m1', pinned: true)).isPinned, isTrue);
    expect(
      (requests.last.$1, requests.last.$2),
      ('PUT', '/api/v1/messages/m1/pin'),
    );
    // An older server says nothing about pins.
    answer = (request, _) => reply(request, 200, _message);
    expect((await api.pin('m1', pinned: false)).isPinned, isFalse);
    expect(
      (requests.last.$1, requests.last.$2),
      ('DELETE', '/api/v1/messages/m1/pin'),
    );

    answer = (request, _) => reply(request, 200, {
      'pins': [
        {
          'message': {..._message, 'pinned': true},
          'pinned_by': 'u2',
          'pinned_by_name': 'Ben',
          'pinned_at': '2026-12-27T10:00:00Z',
        },
      ],
    });
    final [pin] = await api.pins('c1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('GET', '/api/v1/channels/c1/pins'),
    );
    expect((pin.message.id, pin.by, pin.byName), ('m1', 'u2', 'Ben'));
  });

  test('asks how much a copy of a channel is, and tells the channel', () async {
    answer = (request, _) => reply(request, 200, {
      'messages': 12, 'pictures': 2, 'others': 1, 'bytes': 300, //
      'left_out': 1, 'left_out_bytes': 5000, 'first_seq': 4, 'last_seq': 90,
    });
    final size = await api.copySize(
      'c1',
      since: DateTime.utc(2026, 1, 2),
      largest: 1000,
    );
    expect(
      (requests.last.$1, requests.last.$2),
      (
        'GET',
        '/api/v1/channels/c1/copy?since=2026-01-02T00%3A00%3A00.000Z&largest=1000',
      ),
    );
    expect((size.messages, size.leftOut, size.lastSeq), (12, 1, 90));
    expect(CopySize.fromJson(size.toJson()).leftOutBytes, 5000);

    answer = (request, _) =>
        reply(request, 201, {..._message, 'saved_copy': true});
    expect((await api.announceCopy('c1', nonce: 'n')).isSavedCopy, isTrue);
    expect(
      (requests.last.$1, requests.last.$2),
      ('POST', '/api/v1/channels/c1/copy'),
    );
  });

  test('marks messages as decided, lists them and takes them off', () async {
    const mark = {
      'id': 'd1',
      'line': 'Fridays',
      'marked_by': 'u2',
      'marked_by_name': 'Ben',
      'replaced_by': null,
    };
    final decision = {
      ...mark,
      'seq': 12,
      'marked_at': '2026-12-27T10:00:00Z',
      'replaces': 'd0',
      'message': {..._message, 'decision': mark},
    };
    answer = (request, _) => reply(request, 200, decision);
    final made = await api.decide('m1', line: 'Fridays', replaces: 'd0');
    expect(
      (requests.last.$1, requests.last.$2),
      ('PUT', '/api/v1/messages/m1/decision'),
    );
    expect(requests.last.$3, {'line': 'Fridays', 'replaces': 'd0'});
    expect((made.id, made.seq, made.replaces), ('d1', 12, 'd0'));
    expect(made.message!.decision!.markedByName, 'Ben');

    answer = (request, _) => reply(request, 200, {
      'decisions': [
        {...decision, 'message': null, 'line': '', 'replaced_by': 'd2'},
      ],
      'has_more': true,
    });
    final page = await api.decisions('c1', before: 20);
    expect(requests.last.$2, startsWith('/api/v1/channels/c1/decisions?'));
    expect(requests.last.$2, contains('before=20'));
    final [listed] = page.decisions;
    expect(page.hasMore, isTrue);
    expect((listed.message, listed.mark.replacedBy), (null, 'd2'));

    answer = (request, _) => reply(request, 204, null);
    await api.removeDecision('d1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('DELETE', '/api/v1/decisions/d1'),
    );
  });

  test('sends a poll, votes in it, lists the votes and ends it', () async {
    final poll = {
      'question': 'When?',
      'several': false,
      'ends_at': '2026-12-27T10:00:00Z',
      'ended': false,
      'voters': 1,
      'answers': [
        {
          'text': 'Friday',
          'votes': 1,
          'mine': true,
          'people': [
            {'user_id': 'u2', 'name': 'Ben'},
          ],
        },
        {'text': 'Sunday', 'votes': 0, 'mine': false, 'people': <Object>[]},
      ],
    };
    answer = (request, _) => reply(request, 200, {
      ..._message,
      'body': 'When?\n\nUpdate Null9 to vote.',
      'poll': poll,
    });
    final sent = await api.send(
      'c1',
      body: 'When?',
      nonce: 'n1',
      poll: (answers: ['Friday', 'Sunday'], several: false, minutes: 60),
    );
    expect(requests.last.$3, {
      'body': 'When?',
      'nonce': 'n1',
      'poll': {
        'answers': ['Friday', 'Sunday'],
        'several': false,
        'minutes': 60,
      },
    });
    expect(sent.words, 'When?');
    expect(sent.poll!.mine, {0});
    expect(sent.poll!.endsAt, DateTime.utc(2026, 12, 27, 10).toLocal());

    await api.vote('m1', {1});
    expect(
      (requests.last.$1, requests.last.$2),
      ('PUT', '/api/v1/messages/m1/vote'),
    );
    expect(requests.last.$3, {
      'answers': [1],
    });
    await api.endPoll('m1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('POST', '/api/v1/messages/m1/poll/end'),
    );
    answer = (request, _) => reply(request, 200, poll);
    final votes = await api.votes('m1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('GET', '/api/v1/messages/m1/votes'),
    );
    expect(votes.answers.first.people.single, (id: 'u2', name: 'Ben'));
  });

  test('asks when people are free, reads the answers and saves one', () async {
    final times = {
      'title': 'Raid',
      'days': [
        {'starts_at': '2027-01-05T17:00:00Z', 'half_hours': 3},
      ],
      'ends_at': '2027-01-05T18:30:00Z',
      'answered': 1,
      'people': [
        {'user_id': 'u2', 'name': 'Ben'},
      ],
      'mine': false,
      'event': null,
      'answers_deleted': false,
    };
    answer = (request, _) => reply(request, 200, {
      ..._message,
      'body': 'When are you free? Raid',
      'free_times': times,
    });
    final day = AskedDay(DateTime.utc(2027, 1, 5, 17), 3);
    final sent = await api.send(
      'c1',
      body: 'Raid',
      nonce: 'n1',
      freeTimes: [day],
    );
    expect(requests.last.$3, {
      'body': 'Raid',
      'nonce': 'n1',
      'free_times': {
        'days': [
          {'starts_at': '2027-01-05T17:00:00.000Z', 'half_hours': 3},
        ],
      },
    });
    expect(sent.words, 'Raid');
    expect(sent.freeTimes!.days.single.endsAt, sent.freeTimes!.endsAt);

    answer = (request, _) => reply(request, 200, {
      ...times,
      'event': {'id': 'e1', 'starts_at': '2027-01-05T17:30:00Z'},
      'answers': [
        {
          'user_id': 'u2',
          'name': 'Ben',
          'days': ['210'],
        },
      ],
      'version': 'v1',
    });
    final all = await api.freeTimes('m1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('GET', '/api/v1/messages/m1/free-times'),
    );
    expect(all.version, 'v1');
    expect(all.event!.startsAt, DateTime.utc(2027, 1, 5, 17, 30));
    expect(all.answers.single.marks, [
      [FreeMark.free, FreeMark.ifNeedBe, FreeMark.not],
    ]);

    await api.answerFreeTimes(
      'm1',
      all.answers.single.marks,
      insteadOf: all.version,
    );
    expect(
      (requests.last.$1, requests.last.$2),
      ('PUT', '/api/v1/messages/m1/free-times'),
    );
    expect(requests.last.$3, {
      'days': ['210'],
      'instead_of': 'v1',
    });
    await api.answerFreeTimes('m1', null, insteadOf: 'v1');
    expect(requests.last.$3, {'days': <String>[], 'instead_of': 'v1'});

    answer = (request, _) => reply(request, 409, {
      'error': {'code': 'answer_changed', 'message': 'Look at it again.'},
    });
    await expectLater(
      api.answerFreeTimes('m1', null, insteadOf: 'v1'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.problem,
          'problem',
          ApiProblem.answerChanged,
        ),
      ),
    );
  });

  test('starts, reads and decides a vote on a game night', () async {
    const Map<String, dynamic> vote = {
      'games': [
        {
          'name': 'Valheim',
          'votes': 1,
          'mine': true,
          'people': [
            {'user_id': 'u1', 'name': 'Ann'},
          ],
        },
        {'name': 'Rust', 'votes': 1, 'mine': false, 'people': <Object>[]},
      ],
      'times': [
        {
          'starts_at': '2027-01-02T19:00:00Z',
          'votes': 0,
          'mine': false,
          'people': <Object>[],
        },
      ],
      'ends_at': '2027-01-01T17:00:00Z',
      'state': 'tie',
      'reason': null,
      'voters': 2,
      'tie': {
        'games': [0, 1],
        'times': [0],
        'until': '2027-01-02T19:00:00Z',
      },
      'game': null,
      'time': null,
      'channel_id': 'c1',
      'event_id': null,
    };
    final sent = {..._message, 'body': 'Valheim, Rust', 'game_vote': vote};
    answer = (request, _) =>
        reply(request, 200, request.method == 'GET' ? vote : sent);
    final read = await api.send(
      'c2',
      body: '',
      nonce: 'n1',
      gameVote: NewGameVote(
        games: ['Valheim', 'Rust'],
        times: [DateTime.utc(2027, 1, 2, 19).toLocal()],
        channelId: 'c1',
        endsAt: DateTime.utc(2027, 1, 1, 17).toLocal(),
      ),
    );
    final found = read.gameVote!;
    expect(read.words, 'Game night vote: Valheim, Rust');
    expect(found.games.first.people.single, (id: 'u1', name: 'Ann'));
    expect(found.mine.games, {0});
    expect(found.times.single.startsAt.isUtc, isFalse);
    expect(found.state, VoteState.tie);
    expect(found.tie!.games, [0, 1]);
    expect(found.tie!.until.toUtc(), DateTime.utc(2027, 1, 2, 19));

    await api.voteOnGames('m1', (games: {1}, times: {0}));
    await api.voteOnGames('m1', noChoice);
    expect((await api.gameVote('m1')).voters, 2);
    await api.endGameVote('m1');
    await api.decideGameVote('m1', game: 1, time: null);
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        (
          'POST',
          '/api/v1/channels/c2/messages',
          '{body: , nonce: n1, game_vote: {games: [Valheim, Rust], '
              'times: [2027-01-02T19:00:00.000Z], channel_id: c1, '
              'ends_at: 2027-01-01T17:00:00.000Z}}',
        ),
        ('PUT', '/api/v1/messages/m1/game-vote', '{games: [1], times: [0]}'),
        ('PUT', '/api/v1/messages/m1/game-vote', '{games: [], times: []}'),
        ('GET', '/api/v1/messages/m1/game-vote', 'null'),
        ('POST', '/api/v1/messages/m1/game-vote/end', 'null'),
        ('POST', '/api/v1/messages/m1/game-vote/decide', '{game: 1}'),
      ],
    );
  });

  test('lists, makes, changes, deletes and fills in forms', () async {
    const Map<String, dynamic> form = {
      'id': 'f1',
      'version': 3,
      'name': 'Bug report',
      'fields': [
        {
          'id': 'w1',
          'kind': 'choice',
          'name': 'System',
          'hint': '',
          'required': true,
          'choices': ['Windows', 'Linux'],
        },
        {
          'id': 'w2',
          'kind': 'yes_no',
          'name': 'Every time?',
          'hint': 'Try it twice',
          'required': false,
          'choices': <String>[],
        },
      ],
    };
    answer = (request, _) => reply(request, 200, {
      'forms': [form],
    });
    final found = (await api.forms('c1')).single;
    expect(
      (requests.last.$1, requests.last.$2),
      ('GET', '/api/v1/channels/c1/forms'),
    );
    expect(found.fields.first.choices, ['Windows', 'Linux']);

    answer = (request, _) => reply(request, 200, form);
    await api.changeForm(found);
    expect((requests.last.$1, requests.last.$2), ('PUT', '/api/v1/forms/f1'));
    expect(requests.last.$3, {
      'version': 3,
      'name': 'Bug report',
      'fields': [
        form['fields'].first,
        // Only a field to choose from has choices.
        {...form['fields'].last as Json}..remove('choices'),
      ],
    });
    await api.createForm(
      'c1',
      const ChannelForm(
        name: 'Loot',
        fields: [AskedField(kind: FieldKind.line, name: 'Item')],
      ),
    );
    expect(
      (requests.last.$1, requests.last.$2),
      ('POST', '/api/v1/channels/c1/forms'),
    );
    // The server gives out the ids.
    expect(requests.last.$3, {
      'name': 'Loot',
      'fields': [
        {'kind': 'line', 'name': 'Item', 'hint': '', 'required': false},
      ],
    });

    answer = (request, _) => reply(request, 200, {
      ..._message,
      'body': 'Bug report\n\nSystem: Linux',
      'form': {
        'name': 'Bug report',
        'answers': [
          {'name': 'System', 'kind': 'choice', 'value': 'Linux'},
          {'name': 'Every time?', 'kind': 'yes_no', 'value': true},
          {'name': 'Mood', 'kind': 'from_a_newer_server', 'value': 4},
        ],
      },
    });
    final sent = await api.send(
      'c1',
      body: '',
      nonce: 'n1',
      form: (id: 'f1', version: 3, answers: {'w1': 'Linux', 'w2': true}),
    );
    expect(requests.last.$3, {
      'body': '',
      'nonce': 'n1',
      'form': {
        'id': 'f1',
        'version': 3,
        'answers': [
          {'field_id': 'w1', 'value': 'Linux'},
          {'field_id': 'w2', 'value': true},
        ],
      },
    });
    expect(
      [for (final one in sent.form!.answers) one.text],
      ['Linux', 'Yes', '4'],
    );

    answer = (request, _) => reply(request, 400, {
      'error': {
        'code': 'form_wrong',
        'message': 'Some fields of the form are missing or not right.',
        'fields': [
          {'field_id': 'w1', 'problem': 'missing'},
        ],
      },
    });
    await expectLater(
      api.forms('c1'),
      throwsA(
        isA<ApiException>().having((e) => e.fields, 'fields', {
          'w1': 'missing',
        }),
      ),
    );
    answer = (request, _) => reply(request, 409, {
      'error': {'code': 'form_changed', 'message': 'This form was changed.'},
    });
    await expectLater(
      api.changeForm(found),
      throwsA(
        isA<ApiException>().having(
          (e) => e.problem,
          'problem',
          ApiProblem.formChanged,
        ),
      ),
    );
    answer = (request, _) => reply(request, 204, null);
    await api.deleteForm('f1');
    expect(
      (requests.last.$1, requests.last.$2),
      ('DELETE', '/api/v1/forms/f1'),
    );
  });

  group('the message of the day', () {
    test('is read, and an older server has none', () async {
      answer = (request, _) => reply(request, 200, {
        'page': null,
        'is_due': false,
        'message': {
          'id': 'd1',
          'heading': 'Game night',
          'text': 'Bring snacks',
          'author_id': 'u1',
          'author_name': 'Mako',
          'created_at': '2026-12-30T08:00:00Z',
          'ends_at': null,
          'is_new': true,
        },
      });
      final message = (await api.welcome('s1'))!.message!;
      expect(
        (message.id, message.heading, message.text, message.authorName),
        ('d1', 'Game night', 'Bring snacks', 'Mako'),
      );
      expect(
        (message.endsAt, message.isNew, message.hasEnded),
        (null, true, false),
      );
      expect(requests.single.$2, '/api/v1/servers/s1/welcome');
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.welcome('s1'), isNull);
    });

    test('is written, put away and taken down', () async {
      answer = (request, _) => reply(request, 204);
      await api.setDailyMessage(
        's1',
        heading: 'Hi',
        text: '',
        endsAt: DateTime.utc(2027, 1, 3),
      );
      await api.dailyMessageSeen('s1', 'd1');
      await api.removeDailyMessage('s1');
      const path = '/api/v1/servers/s1/daily-message';
      expect(
        [for (final one in requests) (one.$1, one.$2)],
        [('PUT', path), ('PUT', '$path/seen'), ('DELETE', path)],
      );
      expect(requests[0].$3, {
        'heading': 'Hi',
        'text': '',
        'ends_at': '2027-01-03T00:00:00.000Z',
      });
      expect(requests[1].$3, {'id': 'd1'});
    });
  });

  test('lists the files and links of a channel, and who shared them', () async {
    answer = (request, _) => reply(request, 200, {
      'entries': [
        {
          'message': _message,
          'file_ids': ['f1'],
          'links': true,
        },
      ],
      'next': 'm1',
    });
    final page = await api.sharedIn(
      'c1',
      kind: SharedKind.voiceMessages,
      authorId: 'u2',
      name: 'route',
      before: 'm9',
    );
    expect(
      (requests.last.$1, requests.last.$2),
      ('POST', '/api/v1/channels/c1/shared'),
    );
    expect(requests.last.$3, {
      'kind': 'voice_messages',
      'author_id': 'u2',
      'name': 'route',
      'before': 'm9',
    });
    final entry = page.entries.single;
    expect((entry.message.id, entry.hasLinks, page.next), ('m1', true, 'm1'));
    expect(entry.fileIds, {'f1'});
    await api.sharedIn('c1');
    expect(requests.last.$3, isEmpty);

    answer = (request, _) => reply(request, 200, {
      'people': [
        {'user_id': 'u2', 'username': 'ben', 'name': 'Ben'},
      ],
    });
    final [ben] = await api.sharedBy('c1');
    expect(requests.last.$2, '/api/v1/channels/c1/shared/people');
    expect((ben.id, ben.name), ('u2', 'Ben'));
  });

  test('shows what takes up space, and clears and brings back files', () async {
    void asked(String method, String path, [Object? body]) {
      expect((requests.last.$1, requests.last.$2), (method, '/api/v1$path'));
      if (body != null) expect(requests.last.$3, body);
    }

    const total = {'files': 2, 'size': 30};
    answer = (request, _) => reply(request, 200, {
      ...total,
      'channels': [
        {'channel_id': 'c1', ...total},
      ],
      'people': [
        {'user_id': 'u2', 'name': 'Ben', ...total},
      ],
      'kinds': [
        {'kind': 'pictures', ...total},
      ],
      'cleared': [
        {
          'id': 'k1',
          'cleared_by': 'u1',
          'cleared_by_name': 'Ann',
          'cleared_at': '2026-12-27T10:00:00Z',
          'until': '2027-01-03T10:00:00Z',
          ...total,
        },
      ],
    });
    final space = await api.space('s1');
    asked('GET', '/servers/s1/space');
    expect((space.total.files, space.total.size), (2, 30));
    expect(space.channels.single.$1, 'c1');
    expect(space.people.single.$1, 'Ben');
    expect(space.kinds.single.$1, SharedKind.pictures);
    final clearing = space.cleared.single;
    expect((clearing.id, clearing.byName), ('k1', 'Ann'));
    expect(clearing.until, DateTime.utc(2027, 1, 3, 10));

    answer = (request, _) => reply(request, 200, {
      'files': [
        {
          'id': 'f1',
          'name': 'raid.mp4',
          'size': 30,
          'channel_id': 'c1',
          'message_id': 'm1',
          'author_id': 'u2',
          'author_name': 'Ben',
          'sent_at': '2025-03-14T10:00:00Z',
          'pinned': true,
        },
      ],
      'has_more': true,
    });
    final (files, hasMore) = await api.oldFiles(
      's1',
      largerThan: 20,
      olderThan: 365,
      channelId: 'c1',
    );
    asked('POST', '/servers/s1/space/files', {
      'larger_than': 20,
      'older_than': 365,
      'channel_id': 'c1',
    });
    expect(
      (files.single.id, files.single.isPinned, hasMore),
      ('f1', true, true),
    );

    answer = (request, _) => reply(request, 200, {'id': null, ...total});
    final cleared = await api.clearFiles('s1', ['f1', 'f2'], pinnedIds: ['f1']);
    asked('POST', '/servers/s1/space/clearings', {
      'file_ids': ['f1', 'f2'],
      'pinned_file_ids': ['f1'],
    });
    expect(cleared.files, 2);
    expect((await api.bringBack('s1', 'k1')).size, 30);
    asked('DELETE', '/servers/s1/space/clearings/k1');
    await api.freeCleared('k1');
    asked('POST', '/space/free', {'up_to': 'k1'});

    answer = (request, _) => reply(request, 200, {
      'size': 90,
      'most': 100,
      'servers': [
        {'name': 'nullHybrid', ...total},
      ],
      'private': total,
      'cleared': {...total, 'servers': 1, 'up_to': 'k1'},
    });
    final machine = await api.machineSpace();
    asked('GET', '/space');
    expect((machine.size, machine.most, machine.upTo), (90, 100, 'k1'));
    expect((machine.clearedServers, machine.private.size), (1, 30));
  });

  group('the emoji of a server', () {
    const raid = {
      'id': 'e1',
      'name': 'raid',
      'size': 3,
      'added_by': 'u1',
      'created_at': '2026-12-30T08:00:00Z',
    };

    test('are listed, and an older server has none', () async {
      answer = (request, _) => reply(request, 200, {
        'emoji': [raid],
        'max_bytes': 50,
      });
      final list = (await api.serverEmoji('s1'))!;
      expect(
        (list.byName['raid']!.id, list.usedBytes, list.maxBytes),
        ('e1', 3, 50),
      );
      expect(requests.single.$2, '/api/v1/servers/s1/emoji');
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.serverEmoji('s1'), isNull);
    });

    test('are added with their name and picture', () async {
      answer = (request, _) => reply(request, 201, raid);
      final added = await api.addEmoji(
        's1',
        'raid',
        Uint8List.fromList([1, 2, 3]),
      );
      expect(added.addedBy, 'u1');
      expect(requests.single.$3, {'name': 'raid', 'image': 'AQID'});
    });

    test('are named beside a message and a reaction', () async {
      answer = (request, _) => reply(request, 200, {
        ..._message,
        'emoji': {'raid': 'e1'},
        'reactions': [
          {
            'emoji': ':raid:',
            'custom_id': 'e1',
            'count': 1,
            'mine': true,
            'people': <Object>[],
          },
        ],
      });
      final message = await api.react(
        'm1',
        ':raid:',
        customId: 'e1',
        reacted: true,
      );
      expect(requests.single.$3, {
        'emoji': ':raid:',
        'custom_id': 'e1',
        'reacted': true,
      });
      expect(message.emoji, {'raid': 'e1'});
      expect(message.reactions.single.customId, 'e1');
    });
  });

  group('the GIFs of a server', () {
    const dance = {
      'id': 'g1',
      'name': 'Happy dance',
      'size': 3,
      'added_by': 'u1',
      'created_at': '2026-12-30T08:00:00Z',
    };

    test('are listed, and an older server has none', () async {
      answer = (request, _) => reply(request, 200, {
        'gifs': [dance],
        'max_bytes': 50,
      });
      final list = (await api.serverGifs('s1'))!;
      expect((list.all.single.name, list.maxBytes), ('Happy dance', 50));
      expect(requests.single.$2, '/api/v1/servers/s1/gifs');
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.serverGifs('s1'), isNull);
    });

    test('are added, renamed and removed', () async {
      answer = (request, _) => reply(request, 201, dance);
      final added = await api.addGif(
        's1',
        'Happy dance',
        Uint8List.fromList([1, 2, 3]),
      );
      expect(added.id, 'g1');
      expect(requests.last.$3, {'name': 'Happy dance', 'file': 'AQID'});
      answer = (request, _) => reply(request, 200, dance);
      await api.renameGif('s1', 'g1', 'Rave');
      expect(requests.last.$1, 'PATCH');
      expect(requests.last.$2, '/api/v1/servers/s1/gifs/g1');
      expect(requests.last.$3, {'name': 'Rave'});
      await api.removeGif('s1', 'g1');
      expect(requests.last.$1, 'DELETE');
      expect(requests.last.$2, '/api/v1/servers/s1/gifs/g1');
    });

    test('become a file for a message without an upload', () async {
      answer = (request, _) => reply(request, 201, {
        'id': 'f1',
        'name': 'Happy dance.gif',
        'size': 3,
      });
      expect(await api.shareGif('c1', 'g1'), 'f1');
      expect(requests.single.$2, '/api/v1/channels/c1/gifs');
      expect(requests.single.$3, {'gif_id': 'g1'});
    });
  });

  group('reading a file', () {
    Future<void> send(HttpRequest request, List<int> bytes) async {
      request.response.add(bytes);
      await request.response.close();
    }

    test('gives what the server holds', () async {
      api.token = 'secret';
      answer = (request, _) => send(request, [0, 255, 7]);
      expect(await api.readFile('f1', limit: 3), [0, 255, 7]);
      expect(requests.single.$1, 'GET');
      expect(requests.single.$2, '/api/v1/files/f1');
      expect(requests.single.$4, 'Bearer secret');
    });

    test('stops when there is more than the app wants to hold', () async {
      answer = (request, _) => send(request, List.filled(200000, 1));
      await expectLater(
        api.readFile('f1', limit: 199999),
        throwsA(isA<ApiException>()),
      );
    });

    test('stops where the app has enough of it', () async {
      final never = Completer<void>();
      addTearDown(never.complete);
      answer = (request, _) async {
        request.response.add(List.filled(200000, 1));
        await request.response.flush();
        await never.future;
      };
      expect(await api.readStart('f1', bytes: 1000), List.filled(1000, 1));
      answer = (request, _) => send(request, [1, 2]);
      expect(await api.readStart('f1', bytes: 1000), [1, 2]);
    });

    test('says why the server refused', () async {
      answer = (request, _) => reply(request, 410, {
        'error': {'code': 'gone', 'message': 'That file was lost.'},
      });
      await expectLater(
        api.readFile('f1', limit: 10),
        throwsA(
          isA<ApiException>()
              .having((e) => e.message, 'message', 'That file was lost.')
              .having((e) => e.problem, 'problem', ApiProblem.notFound),
        ),
      );
    });

    test('writes it to a file, and says how far it is', () async {
      final folder = await Directory.systemTemp.createTemp('null9-test');
      addTearDown(() => folder.delete(recursive: true));
      final target = File('${folder.path}/f');
      final progress = <int>[];
      answer = (request, _) => send(request, List.filled(200000, 1));
      await api.downloadFile(
        'f1',
        target,
        size: 200000,
        onProgress: progress.add,
      );
      expect(await target.length(), 200000);
      expect(progress.last, 200000);

      // A disk that can't take it is not a server that does not answer.
      await expectLater(
        api.downloadFile('f1', File('${folder.path}/none/f'), size: 200000),
        throwsA(isA<FileSystemException>()),
      );

      await expectLater(
        api.downloadFile('f1', target, size: 1000),
        throwsA(isA<ApiException>()),
        reason: 'more than the server said',
      );
      expect(await target.length(), lessThanOrEqualTo(1000));
    });

    test('may take long, but not stand still', () async {
      answer = (request, _) async {
        request.response.bufferOutput = false;
        for (var part = 0; part < 4; part++) {
          request.response.add([part]);
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        await request.response.close();
      };
      expect(await api.readFile('f1', limit: 10), [0, 1, 2, 3]);

      answer = (request, _) async {
        request.response.bufferOutput = false;
        request.response.add([1]);
        await request.response.flush();
      };
      await expectLater(
        api.readFile('f1', limit: 10),
        throwsA(ApiException.offline),
      );
    });
  });

  test('signs in without a token, then sends the one it is given', () async {
    answer = (request, _) => reply(request, 200, {
      'account': {
        'id': 'u1',
        'username': 'ann',
        'display_name': 'Ann',
        'is_admin': true,
      },
      'token': 'secret',
    });
    final signedIn = await api.signIn(username: 'ann', password: 'long enough');
    expect(signedIn.account.displayName, 'Ann');
    expect(signedIn.account.isAdmin, isTrue);
    expect(requests.single.$2, '/api/v1/sign-in');
    expect(requests.single.$4, isNull);

    api.token = signedIn.token;
    answer = (request, _) => reply(request, 204);
    await api.signOut();
    expect(requests.last.$4, 'Bearer secret');
  });

  test('sends a code only when there is one', () async {
    Json refusal(String code) => {
      'error': {'code': code, 'message': 'No.'},
    };
    for (final (typed, said, problem) in [
      (null, 'two_factor_needed', ApiProblem.codeNeeded),
      (const CodeProof('123456'), 'two_factor_wrong', ApiProblem.codeWrong),
    ]) {
      answer = (request, _) => reply(request, 403, refusal(said));
      await expectLater(
        api.signIn(username: 'ann', password: 'long enough', proof: typed),
        throwsA(
          isA<ApiException>().having((e) => e.problem, 'problem', problem),
        ),
      );
      final sent = requests.last.$3! as Json;
      expect(sent.containsKey('code'), typed != null);
      expect(sent['code'], typed?.code);
    }
  });

  test(
    'reads what a security key has to answer, and sends the answer',
    () async {
      answer = (request, _) => reply(request, 403, {
        'error': {
          'code': 'two_factor_needed',
          'message': 'No.',
          'second_step': {
            'has_app': false,
            'security_key': {
              'challenge_id': 'c1',
              'publicKey': {'rpId': 'voice.example.org'},
            },
          },
        },
      });
      Future<void> signIn([Proof? proof]) =>
          api.signIn(username: 'ann', password: 'long enough', proof: proof);
      final asked = await signIn().then<SecondStep?>(
        (_) => null,
        onError: (Object error) => (error as ApiException).secondStep,
      );
      expect(asked!.hasApp, isFalse);
      expect(asked.key!.publicKey, {'rpId': 'voice.example.org'});

      answer = (request, _) => reply(request, 403, {
        'error': {'code': 'security_key_wrong', 'message': 'No.'},
      });
      await expectLater(
        signIn(KeyProof(asked.key!.id, {'id': 'AQID'})),
        throwsA(
          isA<ApiException>().having(
            (e) => e.problem,
            'problem',
            ApiProblem.keyWrong,
          ),
        ),
      );
      expect((requests.last.$3! as Json)['security_key'], {
        'challenge_id': 'c1',
        'credential': {'id': 'AQID'},
      });

      // Not what a Null9 server says.
      answer = (request, _) => reply(request, 403, {
        'error': {
          'code': 'two_factor_needed',
          'message': 'No.',
          'second_step': {'has_app': 'yes'},
        },
      });
      await expectLater(
        signIn(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.problem,
            'problem',
            ApiProblem.notNull9,
          ),
        ),
      );
    },
  );

  test('turns two-factor sign-in on and off', () async {
    api.token = 'secret';
    answer = (request, _) => reply(request, 200, {
      'is_available': true,
      'is_on': true,
      'recovery_codes_left': 7,
    });
    final status = await api.twoFactor();
    expect((status.isAvailable, status.isOn), (true, true));
    expect(status.recoveryCodesLeft, 7);

    answer = (request, _) =>
        reply(request, 200, {'key': 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'});
    expect(
      (await api.startTwoFactor(const Password('pw'))).inGroups,
      startsWith('ABCD EFGH'),
    );

    const codes = ['abcd-efgh-2345-mnop'];
    answer = (request, _) => reply(request, 200, {'recovery_codes': codes});
    expect(await api.confirmTwoFactor('123456', signOutOthers: true), codes);
    expect(requests.last.$3, {'code': '123456', 'sign_out_others': true});
    expect(
      await api.newRecoveryCodes(
        const Password('pw'),
        proof: const CodeProof('123456'),
      ),
      codes,
    );

    answer = (request, _) => reply(request, 204);
    await api.turnOffTwoFactor(
      const Password('pw'),
      proof: CodeProof(codes.single),
    );
    expect(requests.last.$3, {'password': 'pw', 'code': codes.single});
    expect(requests.map((request) => '${request.$1} ${request.$2}'), [
      'GET /api/v1/me/two-factor',
      'POST /api/v1/me/two-factor',
      'POST /api/v1/me/two-factor/confirm',
      'POST /api/v1/me/two-factor/recovery-codes',
      'POST /api/v1/me/two-factor/off',
    ]);
  });

  test('adds and removes security keys', () async {
    api.token = 'secret';
    answer = (request, _) => reply(request, 200, {
      'is_available': true,
      'is_on': true,
      'has_app': false,
      'recovery_codes_left': 8,
      'are_security_keys_available': true,
      'security_keys': [
        {
          'id': 'k1',
          'name': 'Blue',
          'created_at': '2026-12-29T08:00:00Z',
          'last_used_at': null,
        },
      ],
    });
    final status = await api.twoFactor();
    expect((status.hasApp, status.canAddKeys), (false, true));
    expect(status.keys.single.name, 'Blue');
    expect(status.keys.single.usedAt, isNull);

    answer = (request, _) => reply(request, 200, {
      'challenge_id': 'c1',
      'publicKey': {'challenge': 'AAEC'},
    });
    const proof = CodeProof('123456');
    final challenge = await api.startSecurityKey(
      const Password('pw'),
      proof: proof,
    );
    expect(requests.last.$3, {'password': 'pw', 'code': '123456'});

    // It had another second step, so there are no new codes.
    answer = (request, _) => reply(request, 200, {'recovery_codes': []});
    final codes = await api.confirmSecurityKey(
      KeyProof(challenge.id, const {'id': 'AQID'}),
      name: 'Blue',
      signOutOthers: false,
    );
    expect(codes, isEmpty);
    expect(requests.last.$3, {
      'challenge_id': 'c1',
      'credential': {'id': 'AQID'},
      'name': 'Blue',
      'sign_out_others': false,
    });

    answer = (request, _) => reply(request, 204);
    await api.removeSecurityKey('k1', const Password('pw'), proof: proof);
    await api.removeAuthenticatorApp(const Password('pw'), proof: proof);
    expect(requests.map((request) => '${request.$1} ${request.$2}').skip(1), [
      'POST /api/v1/me/two-factor/security-keys',
      'POST /api/v1/me/two-factor/security-keys/confirm',
      'POST /api/v1/me/two-factor/security-keys/k1/remove',
      'POST /api/v1/me/two-factor/app/remove',
    ]);
  });

  test('adds, uses and removes certificates on smart cards', () async {
    api.token = 'secret';
    answer = (request, _) => reply(request, 200, {
      'is_available': true,
      'is_on': true,
      'has_app': false,
      'recovery_codes_left': 8,
      'are_certificates_available': true,
      'certificates': [
        {
          'id': 'c1',
          'name': 'Work',
          'created_at': '2026-12-29T08:00:00Z',
          'last_used_at': null,
        },
      ],
    });
    final status = await api.twoFactor();
    expect((status.canAddKeys, status.canAddCards), (false, true));
    expect(status.cards.single.name, 'Work');

    const asked = {
      'challenge_id': 'x1',
      'host': 'voice.example.org',
      'account_id': '00000000-0000-0000-0000-000000000001',
      'challenge': 'AAEC',
      'keys': [
        {'id': 'c1', 'public_key_hash': 'AQID'},
      ],
    };
    answer = (request, _) => reply(request, 403, {
      'error': {
        'code': 'two_factor_needed',
        'message': 'No.',
        'second_step': {'has_app': false, 'certificate': asked},
      },
    });
    final step = await api
        .startCard(const Password('pw'))
        .then<SecondStep?>(
          (_) => null,
          onError: (Object error) => (error as ApiException).secondStep,
        );
    final card = step!.card!;
    expect(
      (card.id, card.host, card.challenge),
      ('x1', 'voice.example.org', 'AAEC'),
    );
    expect(card.accountId, asked['account_id']);
    expect(card.keys, {'AQID': 'c1'});

    final signature = Uint8List.fromList([1, 2, 3]);
    final proof = CardProof(card.id, 'c1', signature);
    answer = (request, _) => reply(request, 403, {
      'error': {'code': 'certificate_wrong', 'message': 'No.'},
    });
    await expectLater(
      api.startCard(const Password('pw'), proof: proof),
      throwsA(
        isA<ApiException>().having(
          (e) => e.problem,
          'problem',
          ApiProblem.cardWrong,
        ),
      ),
    );
    expect(requests.last.$3, {
      'password': 'pw',
      'certificate': {
        'challenge_id': 'x1',
        'certificate_id': 'c1',
        'signature': 'AQID',
      },
    });

    answer = (request, _) => reply(request, 200, {'recovery_codes': []});
    await api.confirmCard(
      NewCard('x2', Uint8List.fromList([0]), signature),
      name: 'Home',
      signOutOthers: true,
    );
    expect(requests.last.$3, {
      'challenge_id': 'x2',
      'public_key': 'AA',
      'signature': 'AQID',
      'name': 'Home',
      'sign_out_others': true,
    });
    answer = (request, _) => reply(request, 204);
    await api.removeCard('c1', const Password('pw'), proof: proof);
    expect(requests.map((request) => '${request.$1} ${request.$2}').skip(2), [
      'POST /api/v1/me/two-factor/certificates',
      'POST /api/v1/me/two-factor/certificates/confirm',
      'POST /api/v1/me/two-factor/certificates/c1/remove',
    ]);
  });

  test('reads a page of messages', () async {
    answer = (request, _) => reply(request, 200, {
      'messages': [_message],
      'has_more': true,
    });
    final page = await api.messages('c1', before: 9);
    expect(requests.single.$2, '/api/v1/channels/c1/messages?before=9');
    expect(page.hasMore, isTrue);
    expect(page.messages.single.body, 'Hello');
    expect(page.messages.single.files.single.name, 'notes.txt');
    expect(page.messages.single.replyCount, 2);
    expect(
      page.messages.single.createdAt.toUtc(),
      DateTime.utc(2026, 12, 26, 10),
    );
  });

  test('gives, reads and removes the words in a picture', () async {
    answer = (request, _) => request.method == 'GET'
        ? reply(request, 200, {'words': 'Route test'})
        : reply(request, 204);
    await api.setPictureWords('f1', 'Route test');
    expect(requests.single.$3, {'words': 'Route test'});
    expect(await api.pictureWords('f1'), 'Route test');
    await api.removePictureWords('f1');
    expect(requests.map((request) => '${request.$1} ${request.$2}'), [
      'PUT /api/v1/files/f1/words',
      'GET /api/v1/files/f1/words',
      'DELETE /api/v1/files/f1/words',
    ]);
  });

  test('says in which pictures a search found words', () async {
    answer = (request, _) => reply(request, 200, {
      'messages': [
        {
          ..._message,
          'files': [
            {'id': 'f1', 'name': 'a.png', 'size': 5, 'has_words': true},
          ],
        },
      ],
      'has_more': false,
      'found_in_pictures': ['f1'],
    });
    final found = await api.search('s1', 'route');
    expect(found.foundInPictures, {'f1'});
    expect(found.messages.single.files.single.hasWords, isTrue);
  });

  test('sends a reply with its nonce', () async {
    answer = (request, _) => reply(request, 201, _message);
    await api.send('c1', body: 'Hi', nonce: 'n1', threadRootId: 'm0');
    expect(requests.single.$3, {
      'body': 'Hi',
      'nonce': 'n1',
      'thread_root_id': 'm0',
    });
  });

  test('searches, lists threads and makes channels', () async {
    answer = (request, _) => reply(
      request,
      request.method == 'PUT' ? 204 : 200,
      switch (request.uri.path) {
        '/api/v1/servers/s1/search' => {
          'messages': [_message],
          'has_more': true,
        },
        '/api/v1/servers/s1/threads' => {
          'threads': [
            {
              'root': _message,
              'last_seq': 9,
              'read_seq': 8,
              'unread': 1,
              'mentions': 0,
            },
          ],
          'has_more': false,
        },
        '/api/v1/servers/s1/channels' => {'id': 'c9', 'name': 'Lounge'},
        '/api/v1/messages/m1' => _message,
        '/api/v1/channels/c1/share' => {'url': 'wss://x', 'token': 't'},
        _ => null,
      },
    );
    final found = await api.search('s1', 'hello', before: 9);
    expect((found.messages.single.body, found.hasMore), ('Hello', true));
    final threads = await api.threads('s1', before: 10);
    expect(threads.threads.single.root.id, 'm1');
    expect(threads.threads.single.lastSeq, 9);
    final id = await api.createChannel(
      's1',
      name: 'Lounge',
      kind: ChannelKind.voice,
      sound: const VoiceSound(mode: SoundMode.music, kbps: 128),
    );
    expect(id, 'c9');
    expect((await api.message('m1')).seq, 7);
    await api.follow('m1', isFollowing: false);
    for (final withSound in [false, true]) {
      await api.shareInCall('c1', withSound: withSound);
    }
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('POST', '/api/v1/servers/s1/search', '{query: hello, before: 9}'),
        ('GET', '/api/v1/servers/s1/threads?before=10', 'null'),
        (
          'POST',
          '/api/v1/servers/s1/channels',
          '{name: Lounge, kind: voice, sound: {mode: music, kbps: 128}}',
        ),
        ('GET', '/api/v1/messages/m1', 'null'),
        ('PUT', '/api/v1/messages/m1/follow', '{following: false}'),
        ('POST', '/api/v1/channels/c1/share', 'null'),
        ('POST', '/api/v1/channels/c1/share?sound=true', 'null'),
      ],
    );
  });

  test('starts a new channel from its group', () async {
    answer = (request, _) => reply(request, 201, {'id': 'c9'});
    await api.createChannel(
      's1',
      name: 'News',
      kind: ChannelKind.text,
      groupId: 'g1',
      overrides: const [
        PermissionOverride(Subject.role('r1'), deny: {'send_messages'}),
      ],
      addsToGroup: true,
    );
    expect(requests.single.$3, {
      'name': 'News',
      'kind': 'text',
      'group_id': 'g1',
      'overrides': [
        {
          'role_id': 'r1',
          'allow': <String>[],
          'deny': ['send_messages'],
          'knows_parts': true,
        },
      ],
      'follows_group': true,
    });
  });

  test('reads and changes the games with news', () async {
    const game = {
      'id': 'g1',
      'app_id': 252490,
      'name': 'Rust',
      'channel_id': 'c1',
      'only_updates': true,
      'works': null,
    };
    answer = (request, _) => switch (request.method) {
      'GET' => reply(request, 200, {
        'is_on': true,
        'games': [
          game,
          {...game, 'id': 'g2', 'works': false},
        ],
      }),
      'DELETE' => reply(request, 204),
      _ => reply(request, request.method == 'POST' ? 201 : 200, game),
    };
    final list = await api.gameNews.list('s1');
    expect(list.isOn, isTrue);
    expect([for (final one in list.games) one.works], [null, false]);
    expect(list.games.first.name, 'Rust');
    await api.gameNews.add(
      's1',
      appId: 252490,
      name: 'Rust',
      channelId: 'c1',
      onlyUpdates: false,
    );
    await api.gameNews.change(
      'g1',
      name: 'Rust 2',
      channelId: 'c2',
      onlyUpdates: true,
    );
    await api.gameNews.remove('g1');
    expect(
      [
        for (final (method, path, body, _) in requests) [method, path, body],
      ],
      [
        ['GET', '/api/v1/servers/s1/game-news', null],
        [
          'POST',
          '/api/v1/servers/s1/game-news',
          {
            'app_id': 252490,
            'name': 'Rust',
            'channel_id': 'c1',
            'only_updates': false,
          },
        ],
        [
          'PATCH',
          '/api/v1/game-news/g1',
          {'name': 'Rust 2', 'channel_id': 'c2', 'only_updates': true},
        ],
        ['DELETE', '/api/v1/game-news/g1', null],
      ],
    );
  });

  test('reads and changes tournaments', () async {
    const base = '/api/v1/tournaments/t1';
    final about = {
      'id': 't1',
      'channel_id': 'c1',
      'title': 'Cup',
      'kind': 'knockout',
      'made_by': 'u1',
      'players_report': false,
    };
    final sides = [
      {'entrant': 0, 'winner_of': null},
      {'entrant': 1, 'winner_of': null},
    ];
    final whole = {
      ...about,
      'entrants': [
        {'name': 'Reds', 'user_ids': <String>[]},
        {
          'name': null,
          'user_ids': ['u1'],
        },
      ],
      'matches': [
        {
          'number': 0,
          'round': 0,
          'place': 0,
          'sides': sides,
          'version': 3,
          'is_next': true,
          'result': null,
        },
      ],
    };
    answer = (request, _) => switch (request.uri.path) {
      '/api/v1/servers/s1/tournaments' => reply(request, 200, {
        'tournaments': [
          {
            ...about,
            'entrants': 2,
            'matches': 1,
            'played': 0,
            'is_over': false,
            'winners': <Object>[],
            'own_next': {
              'number': 0,
              'opponent': {'name': 'Reds', 'user_ids': <String>[]},
            },
          },
          {...about, 'kind': 'swiss'},
        ],
      }),
      '$base/me' => reply(request, 204),
      _ when request.method == 'DELETE' => reply(request, 204),
      _ => reply(request, 200, whole),
    };

    final list = await api.tournaments.list('s1');
    expect(list.single.ownOpponent!.name, 'Reds');
    final tournament = await api.tournaments.get('t1');
    expect(tournament.entrants.last.userIds, ['u1']);
    await api.tournaments.create(
      'c1',
      title: 'Cup',
      kind: tournament.kind,
      entrants: tournament.entrants,
    );
    await api.tournaments.letPlayersReport('t1', on: true);
    final match = tournament.matches.single;
    await api.tournaments.setResult(
      't1',
      match,
      const MatchResult(winner: 1, scores: (2, 3)),
    );
    await api.tournaments.setResult('t1', match, null);
    await api.tournaments.leave('t1');
    await api.tournaments.delete('t1');

    expect(
      [for (final (method, path, body, _) in requests) (method, path, body)],
      [
            ('GET', '/api/v1/servers/s1/tournaments', null),
            ('GET', base, null),
            (
              'POST',
              '/api/v1/channels/c1/tournaments',
              {
                'title': 'Cup',
                'kind': 'knockout',
                'entrants': [
                  {'name': 'Reds'},
                  {
                    'user_ids': ['u1'],
                  },
                ],
              },
            ),
            ('PATCH', base, {'players_report': true}),
            (
              'PUT',
              '$base/matches/0',
              {
                'version': 3,
                'result': {
                  'winner': 1,
                  'scores': [2, 3],
                },
              },
            ),
            ('PUT', '$base/matches/0', {'version': 3, 'result': null}),
            ('DELETE', '$base/me', null),
            ('DELETE', base, null),
          ]
          .map((one) => (one.$1, one.$2, equals(one.$3)))
          .map(
            (one) => predicate<(String, String, Object?)>(
              (sent) =>
                  sent.$1 == one.$1 &&
                  sent.$2 == one.$2 &&
                  one.$3.matches(sent.$3, {}),
              '${one.$1} ${one.$2}',
            ),
          )
          .toList(),
    );
  });

  test('reads predictions and takes part in them', () async {
    answer = (request, _) => request.method == 'GET'
        ? reply(request, 200, [
            predictionJson(),
            // This version of the app can't show it.
            predictionJson({'id': 'p2', 'answers': 'many'}),
          ])
        : reply(request, 204);
    expect((await api.predictions('c1')).single.id, 'p1');
    requests.clear();
    await api.askPrediction(
      'c1',
      const NewPrediction(
        question: 'Who wins?',
        answers: ['Red', 'Blue'],
        seconds: 60,
      ),
    );
    await api.guess('c1', 'p1', answer: 1, points: 25);
    await api.closePrediction('c1', 'p1');
    await api.settlePrediction('c1', 'p1', 0);
    await api.callOffPrediction('c1', 'p1');
    const all = '/api/v1/channels/c1/predictions';
    expect(
      [for (final (how, where, _, _) in requests) (how, where)],
      [
        ('POST', all),
        ('PUT', '$all/p1/guess'),
        ('POST', '$all/p1/close'),
        ('POST', '$all/p1/result'),
        ('DELETE', '$all/p1'),
      ],
    );
    expect(requests[0].$3, {
      'question': 'Who wins?',
      'answers': ['Red', 'Blue'],
      'seconds': 60,
    });
    expect(requests[1].$3, {'answer': 1, 'points': 25});
    expect(requests[3].$3, {'answer': 0});
  });

  test('reads and changes events', () async {
    final event = {
      'id': 'e1',
      'channel_id': 'c1',
      'made_by': 'u1',
      'title': 'Raid',
      'words': '',
      'starts_at': '2027-01-08T19:30:00Z',
      'ends_at': null,
      'old_starts_at': '2027-01-08T19:00:00Z',
      'called_off': false,
      'called_off_by': null,
      'people': ['u2', 'u1'],
      'reminder': true,
      'may_change': true,
      'post': {'channel_id': 'c2', 'seq': 7, 'may_remove': true},
    };
    answer = (request, _) => request.method == 'DELETE'
        ? reply(request, 204)
        : reply(request, 200, request.method == 'GET' ? [event] : event);
    final read = (await api.plannedEvents('s1')).single;
    // Each device shows its own time.
    expect(read.startsAt.isUtc, isFalse);
    expect(read.startsAt.toUtc(), DateTime.utc(2027, 1, 8, 19, 30));
    expect(read.oldStartsAt?.toUtc(), DateTime.utc(2027, 1, 8, 19));
    expect(read.people, ['u2', 'u1']);
    expect(read.isComing, isTrue);
    expect((read.post!.channelId, read.post!.seq), ('c2', 7));
    expect(read.post!.mayRemove, isTrue);
    final plan = EventPlan(
      title: 'Raid',
      startsAt: read.startsAt,
      channelId: 'c1',
    );
    await api.planEvent('s1', plan, nonce: 'n1');
    await api.changeEvent('e1', plan);
    await api.changeEvent(
      'e1',
      EventPlan(
        title: 'Raid',
        startsAt: read.startsAt,
        channelId: 'c1',
        setsPost: true,
      ),
    );
    await api.removeEventPost('e1');
    await api.callOffEvent('e1');
    await api.answerEvent('e1', isComing: true);
    await api.setEventReminder('e1', on: false);
    await api.setEventReminders(false);
    const sent = {
      'title': 'Raid',
      'words': '',
      'starts_at': '2027-01-08T19:30:00.000Z',
      'ends_at': null,
      'channel_id': 'c1',
    };
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('GET', '/api/v1/servers/s1/events', 'null'),
        ('POST', '/api/v1/servers/s1/events', '${{...sent, 'nonce': 'n1'}}'),
        ('PUT', '/api/v1/events/e1', '$sent'),
        // Null takes it away, and left out it stays.
        ('PUT', '/api/v1/events/e1', '${{...sent, 'post_in': null}}'),
        ('DELETE', '/api/v1/events/e1/post', 'null'),
        ('DELETE', '/api/v1/events/e1', 'null'),
        ('PUT', '/api/v1/events/e1/answer', '{coming: true}'),
        ('PUT', '/api/v1/events/e1/reminder', '{on: false}'),
        ('PUT', '/api/v1/me/event-reminders', '{on: false}'),
      ],
    );
  });

  test('reads and changes the notification settings', () async {
    answer = (request, _) => request.method == 'GET'
        ? reply(request, 200, {
            'do_not_disturb': true,
            'accepts_pokes': true,
            'event_reminders': false,
            'servers': {'s1': 'nothing', 's2': 'from a newer server'},
            'channels': {'c1': 'all'},
            'muted_servers': ['s2'],
            'muted_channels': ['c2'],
          })
        : reply(request, 204);
    final settings = await api.notificationSettings();
    expect(settings.doNotDisturb, isTrue);
    expect(settings.acceptsPokes, isTrue);
    expect(settings.eventReminders, isFalse);
    expect(settings.servers, {'s1': NotifyLevel.nothing});
    expect(settings.channels, {'c1': NotifyLevel.all});
    expect(settings.isServerMuted('s2'), isTrue);
    expect(settings.isServerMuted('s1'), isFalse);
    expect(settings.isChannelMuted('c2'), isTrue);
    await api.muteServer('s1', true);
    await api.muteChannel('c1', false);
    await api.setDoNotDisturb(false);
    await api.setServerNotifications('s1', NotifyLevel.mentions);
    await api.setChannelNotifications('c1', null);
    await api.setAcceptsPokes(false);
    await api.poke('s1', 'u1', message: 'Hey');
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('GET', '/api/v1/me/notifications', 'null'),
        ('PUT', '/api/v1/servers/s1/notifications/mute', '{on: true}'),
        ('PUT', '/api/v1/channels/c1/notifications/mute', '{on: false}'),
        ('PUT', '/api/v1/me/do-not-disturb', '{on: false}'),
        ('PUT', '/api/v1/servers/s1/notifications', '{level: mentions}'),
        ('PUT', '/api/v1/channels/c1/notifications', '{level: null}'),
        ('PUT', '/api/v1/me/pokes', '{on: false}'),
        ('POST', '/api/v1/servers/s1/members/u1/poke', '{message: Hey}'),
      ],
    );
  });

  test('rolls dice and keeps the turns of a call', () async {
    const list = {
      'revision': 5,
      'round': 1,
      'current': 't1',
      'turns': [
        {'id': 't1', 'name': 'Tess', 'user_id': 'u1'},
      ],
    };
    final roll = {
      'id': 'r1',
      'user_id': 'u1',
      'rolled_at': '2026-12-30T12:00:00Z',
      'dice': '1d6+2',
      'what_for': '',
      'rolled': [
        {
          'sides': 6,
          'faces': [4],
          'minus': false,
        },
      ],
      'total': 6,
      'hidden': false,
    };
    answer = (request, _) => switch (request.uri.pathSegments.last) {
      'table' => reply(request, 200, {
        'game_master': 'u2',
        ...list,
        'rolls': [roll],
      }),
      'rolls' => reply(request, 201, roll),
      'game-master' => reply(request, 204),
      _ => reply(request, 200, list),
    };
    final table = await api.table('c1');
    expect(table.gameMaster, 'u2');
    expect(table.turns.toJson(), list);
    expect(table.rolls.single.added, 2);
    expect((await api.rollDice('c1', '1d6+2')).total, 6);
    await api.rollDice('c1', '1d6', hidden: true);
    await api.setGameMaster('c1', on: true);
    await api.setGameMaster('c1', on: false);
    await api.setTurns('c1', table.turns.restarted());
    expect((await api.nextTurn('c1', revision: 5)).revision, 5);
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('GET', '/api/v1/channels/c1/table', 'null'),
        ('POST', '/api/v1/channels/c1/table/rolls', '{dice: 1d6+2}'),
        (
          'POST',
          '/api/v1/channels/c1/table/rolls',
          '{dice: 1d6, hidden: true}',
        ),
        ('PUT', '/api/v1/channels/c1/table/game-master', 'null'),
        ('DELETE', '/api/v1/channels/c1/table/game-master', 'null'),
        ('PUT', '/api/v1/channels/c1/table/turns', '$list'),
        ('POST', '/api/v1/channels/c1/table/turns/next', '{revision: 5}'),
      ],
    );
  });

  test('reads and changes what all devices have in common', () async {
    answer = (request, _) => request.method == 'GET'
        ? reply(request, 200, {
            'settings': {'look.interface': 'dive', 'theme.x': null},
          })
        : reply(request, 204);
    expect(await api.sharedSettings(), {
      'look.interface': 'dive',
      'theme.x': null,
    });
    await api.changeSharedSettings({'look.role_colors': null});
    final (method, path, body, _) = requests.last;
    expect((method, path), ('PATCH', '/api/v1/me/settings'));
    expect(body, {
      'settings': {'look.role_colors': null},
    });
    answer = (request, _) => reply(request, 200, {'settings': []});
    await expectLater(api.sharedSettings(), throwsA(ApiException.notNull9));
  });

  test('asks the AI of the host, and reads what it answered', () async {
    answer = (request, _) => reply(request, 201, {
      ..._message,
      'author_id': deletedAccountId,
      'kind': 'ai_answer',
      'ai_answer': {
        'text': 'Because.',
        'cut_off': true,
        'question_id': 'm0',
        'asked_by': null,
        'asked_by_name': 'Deleted account',
        'given': 3,
        'changed': {
          'message_id': 'm0',
          'name': 'Ann',
          'at': '2026-12-26T12:00:00Z',
        },
      },
    });
    final message = await api.send(
      'c1',
      body: '@ai why?',
      nonce: 'n',
      asksAi: true,
    );
    expect((requests.single.$3! as Map)['ask_ai'], isTrue);
    expect(message.kind, MessageKind.aiAnswer);
    final read = message.aiAnswer!;
    expect((read.text, read.isCutOff, read.given), ('Because.', true, 3));
    expect(read.askedBy, isNull);
    expect(read.changed!.name, 'Ann');

    // Nobody asks by mistake.
    await api.send('c1', body: '@ai why?', nonce: 'n');
    expect((requests.last.$3! as Map).containsKey('ask_ai'), isFalse);
  });

  test('uses the requests of the AI as the server has them', () async {
    answer = (request, _) => reply(request, 200, {
      'answers': false,
      'questions': [
        {
          'question_id': 'q',
          'root_id': 'q',
          'asked_by': 'u1',
          'ahead': 2,
          'answering': false,
        },
      ],
      'count': 4,
      'messages': [
        {'id': 'm1', 'seq': 7},
      ],
    });
    final now = await api.ai.now('c1');
    expect(now.answers, isFalse);
    expect(now.questions.single.ahead, 2);
    expect(await api.ai.answersOf('c1', ['m1']), 4);
    expect(await api.ai.given('m2'), [(id: 'm1', seq: 7)]);
    await api.ai.allow('c1', allowed: true);
    await api.ai.askAgain('m1');
    await api.ai.stop('m1');
    final sent = [
      for (final (method, path, _, _) in requests)
        '$method ${path.substring(path.indexOf(RegExp('/(channels|messages)')))}',
    ];
    expect(sent, [
      'GET /channels/c1/ai',
      'POST /channels/c1/ai/answers',
      'GET /messages/m2/given',
      'PUT /channels/c1/ai',
      'POST /messages/m1/ask',
      'DELETE /messages/m1/ask',
    ]);
    expect(requests[1].$3, {
      'message_ids': ['m1'],
    });
    expect(requests[3].$3, {'allowed': true});
  });

  test('reads how the AI does for a host, and asks a test question', () async {
    answer = (request, _) => reply(request, 200, {
      'is_on': true,
      'model': 'small:8b',
      'words': 'A small model',
      'address': 'http://192.168.1.20:11434/',
      'place': 'home_network',
      'others_could_read': true,
      'last_answer': null,
      'problem': {'kind': 'wrong_key', 'since': '2027-01-01T12:00:00Z'},
      'asked_in_a_day': 1,
      'test': {'is_running': false, 'text': null, 'problem': 'wrong_key'},
      'channels': 0,
      'servers': 0,
    });
    final ai = (await api.ai.onMachine())!;
    expect(ai.problem!.kind, AiProblem.wrongKey);
    expect(ai.othersCouldRead, isTrue);
    expect(ai.lastTook, isNull);
    expect(ai.test, (isRunning: false, text: null));
    await api.ai.test();
    expect(
      [for (final (method, path, _, _) in requests) '$method $path'],
      ['GET /api/v1/ai', 'POST /api/v1/ai/test'],
    );
    answer = (request, _) => reply(request, 404, {
      'error': {'code': 'not_found', 'message': 'Not found.'},
    });
    expect(await api.ai.onMachine(), isNull, reason: 'an older server');
  });

  test('tells why a question was refused, and for how long', () async {
    answer = (request, _) => reply(request, 429, {
      'error': {'code': 'ai_too_many', 'message': 'Wait.', 'wait_seconds': 90},
    });
    await expectLater(
      api.send('c1', body: '@ai?', nonce: 'n', asksAi: true),
      throwsA(
        isA<ApiException>()
            .having((e) => e.code, 'code', 'ai_too_many')
            .having((e) => e.waitSeconds, 'waitSeconds', 90),
      ),
    );
  });

  test('passes on what the server says is wrong', () async {
    answer = (request, _) => reply(request, 403, {
      'error': {'code': 'forbidden', 'message': 'Not allowed here.'},
    });
    await expectLater(
      api.servers(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.problem, 'problem', ApiProblem.forbidden)
            .having((e) => e.message, 'message', 'Not allowed here.'),
      ),
    );
  });

  test('reports an ended session, but not a wrong password', () async {
    var ended = 0;
    api.onSignedOut = (_) => ended++;
    answer = (request, _) => reply(request, 401, {
      'error': {'code': 'unauthorized', 'message': 'No.'},
    });
    await expectLater(
      api.signIn(username: 'ann', password: 'wrong'),
      throwsA(isA<ApiException>()),
    );
    expect(ended, 0);
    api.token = 'old';
    await expectLater(api.servers(), throwsA(isA<ApiException>()));
    expect(ended, 1);
  });

  test('says so when something else answers', () async {
    answer = (request, _) async {
      request.response.write('<html>Welcome to nginx</html>');
      await request.response.close();
    };
    await expectLater(
      api.servers(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.problem,
          'problem',
          ApiProblem.notNull9,
        ),
      ),
    );
  });

  test('never follows a redirect with the token', () async {
    api.token = 'secret';
    answer = (request, _) =>
        request.response.redirect(Uri.parse('/api/v1/elsewhere'));
    await expectLater(api.servers(), throwsA(isA<ApiException>()));
    expect(requests, hasLength(1));
  });

  test('counts silence and refusal as offline', () async {
    final offline = throwsA(
      isA<ApiException>().having(
        (e) => e.problem,
        'problem',
        ApiProblem.offline,
      ),
    );
    answer = (request, _) => Completer<void>().future;
    await expectLater(api.servers(), offline);
    await server.close(force: true);
    await expectLater(api.servers(), offline);
  });

  test('the page of invites is found, without a token', () async {
    api.token = 'secret';
    for (final (status, type, isPage) in [
      (200, ContentType.html, true),
      (200, ContentType.json, false),
      (404, ContentType.html, false),
      (302, ContentType.html, false),
    ]) {
      answer = (request, _) {
        request.response
          ..statusCode = status
          ..headers.contentType = type
          ..write('<!doctype html>');
        return request.response.close();
      };
      expect(await api.hasInvitePage(), isPage, reason: '$status $type');
      expect(requests.last, ('GET', '/invite', null, null));
    }
    await server.close(force: true);
    expect(await api.hasInvitePage(), isFalse);
  });

  group('about a server', () {
    test('needs no account and gives what the host wrote', () async {
      api.token = null;
      answer = (request, _) => reply(request, 200, {
        'host_name': 'Ann',
        'host_contact': 'ann@example.org',
        'youngest_age': 13,
        'privacy_url': 'https://example.org/privacy',
      });
      final host = await api.about();
      expect(requests.single, ('GET', '/api/v1/about', null, null));
      expect((host.name, host.contact), ('Ann', 'ann@example.org'));
      expect(host.youngestAge, 13);
      expect('${host.privacy}', 'https://example.org/privacy');
    });

    test('counts anything else as not saying', () async {
      Future<void> raw(HttpRequest request, int status, String text) async {
        request.response
          ..statusCode = status
          ..write(text);
        await request.response.close();
      }

      for (final (status, text) in [
        (404, '{"error":{"code":"not_found","message":"Not found."}}'),
        (404, '<html>'),
        (200, '<html>'),
        (200, '[]'),
        (200, 'null'),
        (302, ''),
        // More than anyone needs to say this.
        (200, '{"host_name":"Ann","more":"${'x' * 17000}"}'),
      ]) {
        answer = (request, _) => raw(request, status, text);
        expect((await api.about()).saysNothing, isTrue, reason: '$status');
      }
    });

    test('says when the server cannot be reached or is busy', () async {
      answer = (request, _) => reply(request, 502);
      await expectLater(api.about(), throwsA(ApiException.offline));
      answer = (request, _) => reply(request, 429, {
        'error': {'code': 'too_many_requests', 'message': 'Slow down.'},
      });
      await expectLater(api.about(), throwsA(isA<ApiException>()));
    });
  });

  test('reads how the machine does, unless the server can not say', () async {
    api.token = 'secret';
    answer = (request, _) => reply(request, 200, healthJson());
    expect((await api.machineHealth())!.people, 7);
    expect(requests.single, ('GET', '/api/v1/health', null, 'Bearer secret'));

    answer = (request, _) => reply(request, 404, {
      'error': {'code': 'not_found', 'message': 'Not found.'},
    });
    expect(await api.machineHealth(), isNull);
    answer = (request, _) => reply(request, 503, {
      'error': {'code': 'unavailable', 'message': 'Try again.'},
    });
    await expectLater(
      api.machineHealth(),
      throwsA(
        isA<ApiException>().having(
          (error) => error.problem,
          'problem',
          ApiProblem.notReady,
        ),
      ),
    );

    answer = (request, _) => reply(request, 200, [
      {'at': '2026-12-30T12:00:00Z', 'sent': 12.5, 'people': 3},
    ]);
    expect((await api.healthHistory()).single.sent, 13);
    expect(requests.last.$2, '/api/v1/health/history');
  });

  test('says when joining is paused', () async {
    answer = (request, _) => reply(request, 403, {
      'error': {'code': 'joining_paused', 'message': 'Not right now.'},
    });
    await expectLater(
      api.acceptInvite('c0de'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.problem,
          'problem',
          ApiProblem.joiningPaused,
        ),
      ),
    );
  });

  test('says how long slow mode still lasts', () async {
    answer = (request, _) => reply(request, 429, {
      'error': {
        'code': 'slow_mode',
        'message': 'You can write again in 12 seconds.',
        'wait_seconds': 12,
      },
    });
    await expectLater(
      api.about(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.problem, 'problem', ApiProblem.slowMode)
            .having((e) => e.waitSeconds, 'waitSeconds', 12)
            .having((e) => e.isPassing, 'isPassing', isFalse),
      ),
    );
  });

  test('reads the slow mode of a channel, unless the server is older', () {
    const channel = {
      'id': 'c1',
      'name': 'netcode',
      'kind': 'text',
      'topic': '',
      'group_id': null,
      'follows_group': false,
      'read_seq': 0,
      'unread': 0,
      'mentions': 0,
      'permissions': <String>[],
    };
    expect(Channel.fromJson(channel).slowModeSeconds, isNull);
    final slow = Channel.fromJson({
      ...channel,
      'slow_mode_seconds': 30,
      'slow_mode_wait': 12,
    }).withRead();
    expect((slow.slowModeSeconds, slow.slowModeWait), (30, 12));
    expect(const ChannelChange(slowModeSeconds: 0).toJson(), {
      'slow_mode_seconds': 0,
    });
  });

  test('reads the version of a server, unless it is too old to tell', () async {
    api.token = 'secret';
    answer = (request, _) =>
        reply(request, 200, {'version': '0.3.0', 'released': false});
    final version = (await api.serverVersion())!;
    expect(requests.single, ('GET', '/api/v1/version', null, 'Bearer secret'));
    expect(('${version.number}', version.isReleased), ('0.3.0', false));

    answer = (request, _) => reply(request, 404, {
      'error': {'code': 'not_found', 'message': 'Not found.'},
    });
    expect(await api.serverVersion(), isNull);

    answer = (request, _) => reply(request, 200, {
      'version': '0.3.0-test.7',
      'released': true,
      'update': {
        'channel': 'test',
        'state': 'failed',
        'detail': 'space',
        'version': '0.3.0-test.8',
        'at': 12,
      },
    });
    final update = (await api.serverVersion())!.update!;
    expect((update.getsTests, update.at), (true, 12));
    expect(update.says, contains('free disk space'));

    requests.clear();
    answer = (request, _) => reply(request, 204);
    await api.updateServer(
      const Password('long password'),
      proof: const CodeProof('123456'),
    );
    final (method, path, body, _) = requests.single;
    expect((method, path), ('POST', '/api/v1/version/update'));
    expect(body, {'password': 'long password', 'code': '123456'});

    // Whatever else it says must not reach the screen.
    answer = (request, _) =>
        reply(request, 200, {'version': 'Call this number', 'released': true});
    await expectLater(api.serverVersion(), throwsA(isA<ApiException>()));
  });

  test('makes the first account with the setup code', () async {
    answer = (request, _) => reply(request, 200, {'needs_setup': true});
    expect((await api.about()).needsSetup, isTrue);
    for (final said in [
      <String, Object?>{},
      {'needs_setup': 'yes'},
    ]) {
      answer = (request, _) => reply(request, 200, said);
      expect((await api.about()).needsSetup, isFalse);
    }
    requests.clear();
    answer = (request, _) => reply(request, 201, {
      'token': 't',
      'account': {
        'id': 'u1',
        'username': 'ann',
        'display_name': 'ann',
        'is_admin': true,
      },
    });
    final made = await api.setUp(
      code: 'c0de',
      username: 'ann',
      password: 'long enough',
    );
    expect(made.account.isAdmin, isTrue);
    final (method, path, body, _) = requests.single;
    expect((method, path), ('POST', '/api/v1/setup'));
    expect((body! as Map)..remove('device_name'), {
      'code': 'c0de',
      'username': 'ann',
      'password': 'long enough',
    });
  });

  test('a new account says nothing about age', () async {
    answer = (request, _) => reply(request, 201, {
      'token': 't',
      'account': {
        'id': 'u1',
        'username': 'ann',
        'display_name': 'Ann',
        'is_admin': false,
      },
    });
    await api.register(
      invite: 'c0de',
      username: 'ann',
      password: 'long enough',
      displayName: 'Ann',
    );
    expect((requests.single.$3! as Map).keys, {
      'invite',
      'username',
      'password',
      'display_name',
      'device_name',
    });
  });

  test('deletes an account, and hands over or deletes a server', () async {
    answer = (request, _) => reply(request, 204);
    await api.deleteAccount(const Password('long enough'));
    await api.handOver(
      's1',
      'u2',
      const Password('long enough'),
      proof: const CodeProof('1'),
    );
    await api.deleteServer(
      's1',
      const Password('long enough'),
      proof: const CodeProof('2'),
    );
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('POST', '/api/v1/me/delete', '{password: long enough}'),
        (
          'PUT',
          '/api/v1/servers/s1/owner',
          '{user_id: u2, password: long enough, code: 1}',
        ),
        (
          'POST',
          '/api/v1/servers/s1/delete',
          '{password: long enough, code: 2}',
        ),
      ],
    );
  });

  test('asks for a place to watch, and which sign-in this is', () async {
    answer = (request, _) => reply(request, 200, switch (request.method) {
      'POST' => {'url': 'wss://a.example', 'room': 'c1', 'token': 't'},
      _ => [
        {'id': 'x', 'current': false},
        {'id': 'y', 'current': true},
      ],
    });
    final grant = await api.watchCall('c1');
    expect((grant.url, grant.token), ('wss://a.example', 't'));
    expect(await api.sessionId(), 'y');
    expect(
      [for (final (method, path, _, _) in requests) (method, path)],
      [('POST', '/api/v1/channels/c1/watch'), ('GET', '/api/v1/me/sessions')],
    );
  });

  test(
    'asks for a round, starts a ready check, answers and stops it',
    () async {
      final round = {
        'id': 'r1',
        'kind': 'ready_check',
        'started_by': 'u1',
        'text': 'Ann asks if everyone is ready. Update Null9 to answer.',
        'seconds_left': 118,
        'people': [
          {'user_id': 'u1', 'ready': true},
          {'user_id': 'u2', 'ready': false},
        ],
      };
      answer = (request, _) => switch (request.method) {
        // As the server writes it.
        'GET' => () async {
          request.response.write('null');
          await request.response.close();
        }(),
        'POST' => reply(request, 201, round),
        _ => reply(request, 204),
      };
      expect(await api.round('c1'), isNull);
      final started = await api.startReadyCheck('c1');
      expect(started.isReadyCheck, isTrue);
      expect(started.ready, {'u1': true, 'u2': false});
      expect((started.secondsLeft, started.end), (118, null));
      await api.sayReady('c1', 'r1', isReady: true);
      await api.sayReady('c1', 'r1', isReady: false);
      await api.stopRound('c1', 'r1');
      expect(
        [for (final (method, path, _, _) in requests) '$method $path'],
        [
          'GET /api/v1/channels/c1/round',
          'POST /api/v1/channels/c1/round/ready-check',
          'PUT /api/v1/channels/c1/rounds/r1/ready',
          'DELETE /api/v1/channels/c1/rounds/r1/ready',
          'DELETE /api/v1/channels/c1/rounds/r1',
        ],
      );
    },
  );

  test('asks for the time, and starts and stops a timer', () async {
    answer = (request, _) => request.uri.path.endsWith('/clock')
        ? reply(request, 200, {'now': 1767000000123})
        : reply(request, 204);
    expect(await api.serverTime(), 1767000000123);
    await api.startTimer(
      'c1',
      const TimerPlan(
        round: Duration(minutes: 25),
        pause: Duration(minutes: 5),
        rounds: 4,
        name: 'Chess',
      ),
    );
    await api.stopTimer('c1');
    expect(
      [for (final (method, path, _, _) in requests) '$method $path'],
      [
        'GET /api/v1/clock',
        'PUT /api/v1/channels/c1/timer',
        'DELETE /api/v1/channels/c1/timer',
      ],
    );
    expect(requests[1].$3, {
      'round_seconds': 1500,
      'break_seconds': 300,
      'rounds': 4,
      'name': 'Chess',
    });
  });

  test('says who was in the way of a change', () async {
    answer = (request, _) => reply(request, 403, {
      'error': {
        'code': 'forbidden',
        'message': 'That needs a higher role than yours.',
        'user_id': 'u2',
      },
    });
    await expectLater(
      api.permissions.deleteChannel('c1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.problem, 'problem', ApiProblem.forbidden)
            .having((error) => error.userId, 'userId', 'u2'),
      ),
    );
  });

  test('opens, changes and deletes whiteboards', () async {
    const board = {
      'id': 'b1',
      'channel_id': 'c1',
      'name': 'Raid plan',
      'opened_by': null,
      'grid': true,
      'kept': false,
      'is_open': true,
      'background': 'f1',
      'created_at': '2026-12-12T18:00:00Z',
    };
    answer = (request, _) => switch ((request.method, request.uri.path)) {
      ('GET', '/api/v1/channels/c1/boards') => reply(request, 200, [board]),
      ('GET', _) => reply(request, 200, {
        'board': board,
        'shapes': [
          {'id': 's1'},
        ],
      }),
      ('DELETE', '/api/v1/boards/b1') => reply(request, 204, null),
      (_, '/api/v1/boards/b1/close') => reply(request, 204, null),
      _ => reply(request, 200, board),
    };
    final listed = (await api.boards('c1')).single;
    expect(
      (listed.id, listed.name, listed.openedBy),
      ('b1', 'Raid plan', null),
    );
    expect((listed.hasGrid, listed.isKept, listed.isOpen), (true, false, true));
    expect(listed.background, 'f1');
    expect(listed.createdAt.toUtc(), DateTime.utc(2026, 12, 12, 18));
    final (whole, shapes) = await api.board('b1');
    expect(whole.id, 'b1');
    expect(shapes, [
      {'id': 's1'},
    ]);
    requests.clear();
    expect((await api.makeBoard('c1', 'Raid plan')).id, 'b1');
    await api.changeBoard('b1', name: 'Boss');
    await api.changeBoard('b1', hasGrid: false);
    await api.keepBoard('b1');
    await api.setBoardBackground('b1', 'f1');
    await api.setBoardBackground('b1', null);
    await api.openBoard('b1');
    await api.closeBoard('b1');
    await api.deleteBoard('b1');
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('POST', '/api/v1/channels/c1/boards', '{name: Raid plan}'),
        ('PATCH', '/api/v1/boards/b1', '{name: Boss}'),
        ('PATCH', '/api/v1/boards/b1', '{grid: false}'),
        ('PATCH', '/api/v1/boards/b1', '{kept: true}'),
        ('PUT', '/api/v1/boards/b1/background', '{file_id: f1}'),
        ('DELETE', '/api/v1/boards/b1/background', 'null'),
        ('POST', '/api/v1/boards/b1/open', 'null'),
        ('POST', '/api/v1/boards/b1/close', 'null'),
        ('DELETE', '/api/v1/boards/b1', 'null'),
      ],
    );
  });

  test('splits a call into teams, and brings everyone back', () async {
    answer = (request, _) => switch (request.uri.pathSegments.last) {
      'teams' => reply(request, 200, {
        'teams': ['t1', 't2'],
        'people': [
          {'user_id': 'u1', 'result': 'moved'},
          {'user_id': 'u2', 'result': 'asked'},
          {'user_id': 'u3', 'result': 'from_a_newer_server'},
        ],
      }),
      'end' => reply(request, 200, [
        {'user_id': 'u1', 'result': 'elsewhere'},
      ]),
      _ => reply(request, 204),
    };
    const teams = [
      Team('Team 1', ['u1', 'u3']),
      Team('Blue', ['u2'], channelId: 't2'),
    ];
    expect(await api.splitCall('c1', teams), {
      'u1': MoveResult.moved,
      'u2': MoveResult.asked,
    });
    expect(await api.endTeams('c1'), {'u1': MoveResult.elsewhere});
    await api.answerTeams('c1', go: true);
    await api.showTeams('c1', teams);
    await api.hideTeams('c1');
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        (
          'POST',
          '/api/v1/channels/c1/teams',
          '{teams: [{name: Team 1, people: [u1, u3]}, '
              '{channel_id: t2, people: [u2]}]}',
        ),
        ('POST', '/api/v1/channels/c1/teams/end', 'null'),
        ('POST', '/api/v1/channels/c1/teams/answer', '{go: true}'),
        (
          'PUT',
          '/api/v1/channels/c1/teams/shown',
          '{teams: [{name: Team 1, people: [u1, u3]}, '
              '{name: Blue, people: [u2]}]}',
        ),
        ('DELETE', '/api/v1/channels/c1/teams/shown', 'null'),
      ],
    );
  });

  test('makes, renames and limits a temporary channel', () async {
    answer = (request, _) => request.method == 'POST'
        ? reply(request, 201, {'id': 'c9', 'name': 'Match 3'})
        : reply(request, 204, null);
    expect(
      await api.makeTemporaryChannel(
        's1',
        groupId: 'g1',
        name: 'Match 3',
        maxPeople: 5,
      ),
      'c9',
    );
    await api.makeTemporaryChannel('s1', groupId: 'g1', name: 'Match 4');
    await api.renameTemporaryChannel('c9', 'Final');
    await api.limitTemporaryChannel('c9', 8);
    await api.limitTemporaryChannel('c9', null);
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        (
          'POST',
          '/api/v1/servers/s1/channels',
          '{name: Match 3, kind: voice, group_id: g1, temporary: {max_people: 5}}',
        ),
        (
          'POST',
          '/api/v1/servers/s1/channels',
          '{name: Match 4, kind: voice, group_id: g1, temporary: {max_people: null}}',
        ),
        ('PATCH', '/api/v1/channels/c9/temporary', '{name: Final}'),
        ('PATCH', '/api/v1/channels/c9/temporary', '{max_people: 8}'),
        ('PATCH', '/api/v1/channels/c9/temporary', '{max_people: null}'),
      ],
    );
  });

  test('knows a temporary channel, also from an older server', () {
    Channel read(Json more) => Channel.fromJson({
      'id': 'c1',
      'name': 'Match 2',
      'kind': 'voice',
      'topic': '',
      'group_id': 'g1',
      'follows_group': true,
      'read_seq': 0,
      'unread': 0,
      'mentions': 0,
      'permissions': <String>[],
      ...more,
    });
    expect(read({}).temporary, isNull);
    expect(read({'temporary': null}).temporary, isNull);
    final limited = read({
      'temporary': {'made_by': 'u1', 'max_people': 5},
    });
    expect(limited.temporary, const Temporary(madeBy: 'u1', maxPeople: 5));
    expect(limited.withRead().temporary, limited.temporary);
    expect(
      read({
        'temporary': {'made_by': null, 'max_people': null},
      }).temporary,
      const Temporary(),
    );
  });

  test('knows an away channel and a Seerr, also from an older server', () {
    ServerDetails read(Json more) => ServerDetails.fromJson({
      'id': 's1',
      'name': 'nullHybrid',
      'seq': 1,
      'owner_id': 'u1',
      'permissions': <String>[],
      'roles': <Json>[],
      'groups': <Json>[],
      'channels': <Json>[],
      'threads': {'unread': 0, 'mentioned': 0},
      'screen_limits': <String, Object?>{},
      ...more,
    });
    expect(read({}).knowsAway, isFalse);
    expect(read({'away': null}).knowsAway, isTrue);
    expect(read({'away': null}).away, isNull);
    final away = read({
      'away': {'channel_id': 'c1', 'minutes': 20},
    }).withChannels(const []);
    expect(away.away, const Away(channelId: 'c1', minutes: 20));
    expect(
      read({
        'away': {'channel_id': null, 'minutes': 20},
      }).away!.channelId,
      isNull,
    );

    const seerr = 'https://requests.example.com';
    expect(read({}).knowsSeerr, isFalse);
    expect(read({'seerr_address': null}).knowsSeerr, isTrue);
    expect(
      read({'seerr_address': seerr}).withChannels(const []).seerrAddress,
      seerr,
    );
    // A changed server can say anything.
    for (final bad in ['http://requests.example.com', '$seerr/a', 7]) {
      expect(read({'seerr_address': bad}).seerrAddress, isNull);
    }
  });

  group('a profile', () {
    const me = {
      'id': 'u1',
      'username': 'ann',
      'display_name': 'Ann',
      'is_admin': false,
      'about': 'Hi',
      'picture': 'p1',
    };

    test('is read', () async {
      answer = (request, _) => reply(request, 200, {
        'id': 'u2',
        'username': 'ben',
        'display_name': 'Ben',
        'about': 'Radios',
        'picture': null,
      });
      final profile = await api.profile('u2');
      expect((profile.username, profile.about), ('ben', 'Radios'));
      expect(requests.single.$2, '/api/v1/users/u2');
    });

    test('is changed, with only what changed', () async {
      answer = (request, _) => reply(request, 200, me);
      final account = await api.updateMe(about: 'Hi');
      expect((account.about, account.picture), ('Hi', 'p1'));
      expect(requests.single.$1, 'PATCH');
      expect(requests.single.$3, {'about': 'Hi'});
    });

    test('takes a picture as it is, and gives it back', () async {
      int? size;
      answer = (request, _) {
        size = request.contentLength;
        return reply(request, 200, me);
      };
      await api.setPicture(Uint8List.fromList([1, 2, 3]));
      expect(size, 3);
      expect(requests.single.$1, 'PUT');
      expect(requests.single.$3, [1, 2, 3]);
      await api.removePicture();
      expect(requests.last.$1, 'DELETE');

      answer = (request, _) async {
        request.response.add([1, 2, 3]);
        await request.response.close();
      };
      expect(await api.readPicture('p1'), [1, 2, 3]);
      expect(requests.last.$2, '/api/v1/pictures/p1');
    });

    test('writes what is going on in a call, and removes it', () async {
      answer = (request, _) => reply(request, 204);
      await api.setCallLine('c1', 'Last round');
      await api.removeCallLine('c1');
      expect(
        [for (final (method, path, body, _) in requests) '$method $path $body'],
        [
          'PUT /api/v1/channels/c1/call/line {text: Last round}',
          'DELETE /api/v1/channels/c1/call/line null',
        ],
      );
    });

    test('knocks, takes it back, and lets people in', () async {
      answer = (request, _) => reply(request, 204);
      await api.knock('c1', message: 'Hi');
      await api.takeKnockBack('c1');
      await api.letIn('c1', 'u2');
      expect(
        [for (final (method, path, _, _) in requests) '$method $path'],
        [
          'PUT /api/v1/channels/c1/call/knock',
          'DELETE /api/v1/channels/c1/call/knock',
          'POST /api/v1/channels/c1/call/knocks/u2/let-in',
        ],
      );
      answer = (request, _) =>
          reply(request, 200, {'let_in_by': 'u2', 'seconds_left': 40});
      expect(await api.ownKnock('c1'), (letInBy: 'u2', secondsLeft: 40));
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.ownKnock('c1'), null);
      answer = (request, _) => reply(request, 200, [
        {
          'user_id': 'u2',
          'user_name': 'Dax',
          'username': 'dax',
          'message': '',
          'seconds_left': 100,
        },
      ]);
      final knock = (await api.knocks('c1')).single;
      expect(
        (knock.name, knock.username, knock.secondsLeft),
        ('Dax', 'dax', 100),
      );
    });

    test('raises and lowers hands, and starts and ends breaks', () async {
      answer = (request, _) => reply(request, 204);
      await api.setHand('c1', isUp: true);
      await api.setHand('c1', isUp: false);
      await api.lowerHand('c1', 'u2');
      await api.setBreak('c1', isOn: true);
      await api.setBreak('c1', isOn: false);
      expect(
        [for (final (method, path, _, _) in requests) '$method $path'],
        [
          'PUT /api/v1/channels/c1/call/hand',
          'DELETE /api/v1/channels/c1/call/hand',
          'DELETE /api/v1/channels/c1/call/members/u2/hand',
          'PUT /api/v1/channels/c1/call/break',
          'DELETE /api/v1/channels/c1/call/break',
        ],
      );
    });

    test('takes a join sound as it is, and gives it back', () async {
      answer = (request, _) => reply(request, 200, {...me, 'join_sound': 'j1'});
      final account = await api.setJoinSound(Uint8List.fromList([1, 2]));
      expect((account.joinSound, account.hasJoinSounds), ('j1', true));
      expect(requests.single.$1, 'PUT');
      expect(requests.single.$3, [1, 2]);
      await api.removeJoinSound();
      expect(requests.last.$1, 'DELETE');

      var size = 960000;
      answer = (request, _) async {
        request.response.add(Uint8List(size));
        await request.response.close();
      };
      expect(await api.readJoinSound('j1'), hasLength(size));
      expect(requests.last.$2, '/api/v1/join-sounds/j1');
      size++;
      await expectLater(api.readJoinSound('j1'), throwsA(isA<ApiException>()));
    });

    test(
      'sends an effect and a frame together, and a banner as it is',
      () async {
        answer = (request, _) => reply(request, 200, {
          ...me,
          'name_effect': 'ocean',
          'frame': null,
          'banner': 'b1',
        });
        final account = await api.setLook(nameEffect: 'ocean', frame: null);
        expect(
          (account.nameEffect, account.frame, account.banner, account.hasLooks),
          ('ocean', null, 'b1', true),
        );
        expect(
          (requests.last.$1, requests.last.$2),
          ('PUT', '/api/v1/me/look'),
        );
        expect(requests.last.$3, {'name_effect': 'ocean', 'frame': null});

        await api.setBanner(Uint8List.fromList([1, 2]));
        expect(requests.last.$1, 'PUT');
        expect(requests.last.$3, [1, 2]);
        await api.removeBanner();
        expect(
          (requests.last.$1, requests.last.$2),
          ('DELETE', '/api/v1/me/banner'),
        );

        var size = 1000000;
        answer = (request, _) async {
          request.response.add(Uint8List(size));
          await request.response.close();
        };
        expect(await api.readBanner('b1'), hasLength(size));
        expect(requests.last.$2, '/api/v1/banners/b1');
        size++;
        await expectLater(api.readBanner('b1'), throwsA(isA<ApiException>()));

        answer = (request, _) => reply(request, 204);
        await api.permissions.setBannerOff('s1', 'u2', isOff: true);
        expect(
          (requests.last.$1, requests.last.$2),
          ('PUT', '/api/v1/servers/s1/members/u2/banner/off'),
        );
        await api.permissions.setBannerOff('s1', 'u2', isOff: false);
        expect(requests.last.$1, 'DELETE');
      },
    );

    test('is empty of what an older server does not know', () async {
      answer = (request, _) => reply(request, 200, {
        'id': 'u1',
        'username': 'ann',
        'display_name': 'Ann',
        'is_admin': false,
      });
      final account = await api.me();
      expect((account.about, account.picture), (null, null));
      expect((account.hasLooks, account.banner), (false, null));
    });
  });

  group('the themes of a server', () {
    const theme = {
      'id': 't1',
      'name': 'Lava',
      'size': 3,
      'shared_by': 'u2',
      'created_at': '2026-12-27T10:00:00Z',
    };

    test('are listed, shared, read and removed', () async {
      answer = (request, _) => reply(request, 200, [theme]);
      final listed = (await api.serverThemes('s1'))!.single;
      expect((listed.id, listed.name, listed.sharedBy), ('t1', 'Lava', 'u2'));

      int? size;
      answer = (request, _) {
        size = request.contentLength;
        return reply(request, 201, theme);
      };
      final shared = await api.shareTheme('s1', Uint8List.fromList([1, 2, 3]));
      expect((shared.id, size), ('t1', 3));
      expect(requests.last.$1, 'POST');
      expect(requests.last.$2, '/api/v1/servers/s1/themes');
      expect(requests.last.$3, [1, 2, 3]);

      answer = (request, _) async {
        request.response.add([1, 2, 3]);
        await request.response.close();
      };
      expect(await api.readServerTheme('s1', 't1', limit: 3), [1, 2, 3]);
      expect(requests.last.$2, '/api/v1/servers/s1/themes/t1');
      await expectLater(
        api.readServerTheme('s1', 't1', limit: 2),
        throwsA(isA<ApiException>()),
      );

      answer = (request, _) => reply(request, 204, null);
      await api.removeServerTheme('s1', 't1');
      expect(requests.last.$1, 'DELETE');
    });

    test('are not there on an older server', () async {
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.serverThemes('s1'), isNull);
    });
  });

  test('shares games and compares them', () async {
    api.token = 'secret';
    answer = (request, _) => reply(request, 200, {
      'games': [
        {'name': 'Hollow Hills', 'steam_app': 7},
        {'name': 'Kart', 'steam_app': null},
      ],
    });
    const mine = [SharedGame('Hollow Hills', steamApp: 7), SharedGame('Kart')];
    expect(await api.myGames(), mine);

    answer = (request, _) => reply(request, 204);
    await api.changeMyGames(add: mine, remove: ['Old']);
    expect((requests.last.$1, requests.last.$2), ('PATCH', '/api/v1/me/games'));
    expect(requests.last.$3, {
      'add': [
        {'name': 'Hollow Hills', 'steam_app': 7},
        {'name': 'Kart'},
      ],
      'remove': ['Old'],
    });
    await api.stopSharingGames();
    expect(requests.last.$1, 'DELETE');

    answer = (request, _) => reply(request, 200, {
      'games': [
        {
          'name': 'Kart',
          'user_ids': ['ann', 'ben'],
        },
      ],
      'not_sharing': ['cy'],
    });
    final found = await api.compareGames('s1', {'ben', 'cy'});
    expect(requests.last.$2, '/api/v1/servers/s1/games/compare');
    expect(requests.last.$3, {
      'user_ids': ['ben', 'cy'],
    });
    expect(found.games.single.userIds, {'ann', 'ben'});
    expect(found.notSharing, {'cy'});
  });

  group('previews of links', () {
    test('are added, read and removed', () async {
      answer = (request, _) => reply(request, 201, _message);
      await api.addLinkPreview(
        'm1',
        'https://a.example',
        FoundPreview(
          title: 'Peaks',
          description: 'A map',
          picture: Uint8List.fromList([1, 2, 3]),
        ),
      );
      expect(requests.last.$1, 'POST');
      expect(requests.last.$2, '/api/v1/messages/m1/previews');
      expect(requests.last.$3, {
        'url': 'https://a.example',
        'title': 'Peaks',
        'description': 'A map',
        'picture': 'AQID',
      });

      answer = (request, _) async {
        request.response.add([1, 2, 3]);
        await request.response.close();
      };
      expect(await api.readLinkPicture('p1'), [1, 2, 3]);
      expect(requests.last.$2, '/api/v1/link-previews/p1');

      answer = (request, _) => reply(request, 204, null);
      await api.removeLinkPreview('m1', 'p1');
      expect(requests.last.$1, 'DELETE');
      expect(requests.last.$2, '/api/v1/messages/m1/previews/p1');
    });

    test('are named in a message, in the order of the links', () async {
      Map<String, Object?> preview(String id, Object? picture) => {
        'id': id,
        'url': 'https://$id.example',
        'title': 'Peaks',
        'description': '',
        'picture': picture,
      };
      answer = (request, _) => reply(request, 200, {
        ..._message,
        'previews': [
          preview('a', {'width': 420, 'height': 200}),
          preview('b', null),
          preview('c', {'width': 0, 'height': 0}),
        ],
      });
      final message = await api.message('m1');
      expect(
        [for (final one in message.previews) (one.id, one.picture)],
        [('a', (width: 420, height: 200)), ('b', null), ('c', null)],
      );
      answer = (request, _) => reply(request, 200, _message);
      expect((await api.message('m1')).previews, isEmpty);
    });
  });

  group('the sound packs of a server', () {
    const pack = {
      'id': 'p1',
      'name': 'Frogs',
      'size': 3,
      'shared_by': 'u2',
      'created_at': '2026-12-27T10:00:00Z',
    };

    test('are listed, shared, read and removed', () async {
      answer = (request, _) => reply(request, 200, [pack]);
      final listed = (await api.serverSoundPacks('s1'))!.single;
      expect((listed.id, listed.name, listed.sharedBy), ('p1', 'Frogs', 'u2'));

      int? size;
      answer = (request, _) {
        size = request.contentLength;
        return reply(request, 201, pack);
      };
      final shared = await api.shareSoundPack(
        's1',
        Uint8List.fromList([1, 2, 3]),
      );
      expect((shared.id, size), ('p1', 3));
      expect(requests.last.$1, 'POST');
      expect(requests.last.$2, '/api/v1/servers/s1/sound-packs');
      expect(requests.last.$3, [1, 2, 3]);

      answer = (request, _) async {
        request.response.add([1, 2, 3]);
        await request.response.close();
      };
      expect(await api.readServerSoundPack('s1', 'p1', limit: 3), [1, 2, 3]);
      expect(requests.last.$2, '/api/v1/servers/s1/sound-packs/p1');
      await expectLater(
        api.readServerSoundPack('s1', 'p1', limit: 2),
        throwsA(isA<ApiException>()),
      );

      answer = (request, _) => reply(request, 204, null);
      await api.removeServerSoundPack('s1', 'p1');
      expect(requests.last.$1, 'DELETE');
    });

    test('are not there on an older server', () async {
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'not_found', 'message': 'Not found.'},
      });
      expect(await api.serverSoundPacks('s1'), isNull);
    });
  });

  group('guests', () {
    const ends = '2026-12-30T22:20:00Z';
    final endsAt = DateTime.utc(2026, 12, 30, 22, 20);

    test('makes, lists and ends passes', () async {
      const pass = {
        'id': 'p1',
        'made_by': 'u1',
        'expires_at': ends,
        'max_uses': 3,
        'uses': 1,
        'may_speak': false,
        'guests': [
          {'user_id': 'g1', 'name': 'Gus'},
        ],
      };
      answer = (request, _) => reply(request, 201, {
        ...pass,
        'code': 'the-code',
        'older_apps': ['u2'],
      });
      final made = await api.permissions.makeGuestPass(
        'c1',
        minutes: 240,
        maxUses: 3,
        maySpeak: false,
      );
      expect(requests.last.$1, 'POST');
      expect(requests.last.$2, endsWith('/channels/c1/guest-passes'));
      expect(requests.last.$3, {
        'expires_in_minutes': 240,
        'max_uses': 3,
        'may_speak': false,
      });
      expect(made.code, 'the-code');
      expect(made.olderApps, ['u2']);

      answer = (request, _) => reply(request, 200, [pass]);
      final listed = (await api.permissions.guestPasses('c1')).single;
      expect(listed.expiresAt.toUtc(), endsAt);
      expect((listed.uses, listed.maxUses, listed.maySpeak), (1, 3, false));
      expect(listed.guests, [(id: 'g1', name: 'Gus')]);

      answer = (request, _) => reply(request, 204);
      await api.permissions.endGuestPass('c1', 'p1');
      expect(requests.last.$1, 'DELETE');
      expect(requests.last.$2, endsWith('/channels/c1/guest-passes/p1'));
    });

    test('looks at a pass and joins with it', () async {
      answer = (request, _) => reply(request, 200, {
        'server_name': 'nullHybrid',
        'channel_name': 'Lounge',
        'made_by': 'Ann',
        'expires_at': ends,
        'may_speak': true,
        'is_recorded': true,
        'is_someone_there': false,
        'host_name': 'Jo Example',
        'youngest_age': 16,
      });
      final offer = await api.guests.look('the-code');
      expect(requests.last.$2, endsWith('/guest/look'));
      expect(requests.last.$3, {'code': 'the-code'});
      expect((offer.serverName, offer.channelName), ('nullHybrid', 'Lounge'));
      expect((offer.isRecorded, offer.isSomeoneThere), (true, false));
      expect((offer.host.name, offer.host.youngestAge), ('Jo Example', 16));

      answer = (request, _) => reply(request, 201, {
        'token': 't',
        'user_id': 'g1',
        'session_id': 's1',
        'channel_id': 'c1',
        'expires_at': ends,
      });
      final entry = await api.guests.join('the-code', 'Gus');
      expect(requests.last.$3, {'code': 'the-code', 'name': 'Gus'});
      expect((entry.token, entry.userId, entry.sessionId), ('t', 'g1', 's1'));
      expect(entry.expiresAt.toUtc(), endsAt);

      api.token = entry.token;
      answer = (request, _) => reply(request, 200, {
        'url': 'wss://calls',
        'room': 'c1',
        'token': 'x',
      });
      expect((await api.guests.call()).url, 'wss://calls');
      expect(requests.last.$4, 'Bearer t');
      answer = (request, _) => reply(request, 204);
      await api.guests.leave();
      expect(requests.last.$2, endsWith('/guest/leave'));
    });

    test('tells apart why a guest can not come in', () async {
      for (final (code, problem) in [
        ('guest_pass_not_valid', ApiProblem.passNotValid),
        ('guests_off', ApiProblem.guestsOff),
        ('nobody_there', ApiProblem.nobodyThere),
        ('too_many_guests', ApiProblem.tooManyGuests),
        ('name_in_use', ApiProblem.nameInUse),
      ]) {
        answer = (request, _) => reply(request, 409, {
          'error': {'code': code, 'message': 'No.'},
        });
        await expectLater(
          api.guests.join('c', 'Gus'),
          throwsA(
            isA<ApiException>().having((e) => e.problem, 'problem', problem),
          ),
        );
      }
    });
  });

  group('the login service', () {
    const login = FinishedLogin('a1', 's1', 'T');
    const started = {'attempt': 'a1', 'url': 'https://login.example.org/x'};

    test('a sign-in goes through the browser', () async {
      answer = (request, _) => reply(request, 200, started);
      final begun = await api.startLogin(
        'hash',
        const WayBack.port(40123),
        newcomer: const Newcomer(username: 'lou', invite: 'c0de'),
      );
      expect(begun.attempt, 'a1');
      expect(begun.address.host, 'login.example.org');
      final (method, path, body, _) = requests.single;
      expect((method, path), ('POST', '/api/v1/own-login/attempts'));
      expect(body, {
        'secret_hash': 'hash',
        'back': {'port': 40123},
        'device_name': startsWith('Null9 on '),
        'newcomer': {'username': 'lou', 'invite': 'c0de'},
      });

      api.token = 'paused';
      answer = (request, _) => reply(request, 200, {
        'account': {
          'id': 'u1',
          'username': 'lou',
          'display_name': 'Lou',
          'is_admin': false,
        },
        'token': 'new',
      });
      final signedIn = await api.signInWithLogin(
        login.withoutTicket,
        code: 'c',
        proof: const CodeProof('123456'),
      );
      expect(signedIn.token, 'new');
      // So that the session that rests goes on.
      final (_, signInPath, sent, authorization) = requests.last;
      expect(signInPath, '/api/v1/own-login/sign-in');
      expect(sent, {
        'attempt': 'a1',
        'secret': 's1',
        'tie_code': 'c',
        'code': '123456',
      });
      expect(authorization, 'Bearer paused');
    });

    test('an account is tied, and steps are confirmed', () async {
      answer = (request, _) => reply(request, 200, started);
      await api.startOwnLogin(
        'hash',
        const WayBack.link(),
        LoginAim.deleteAccount,
      );
      expect(requests.last.$2, '/api/v1/me/own-login/attempts');
      expect(requests.last.$3, containsPair('aim', 'delete_account'));
      expect(requests.last.$3, containsPair('back', 'android'));
      answer = (request, _) => reply(request, 204);
      await api.confirmLogin(login, LoginAim.deleteAccount);
      expect(requests.last.$2, '/api/v1/me/own-login/confirm');
      expect(requests.last.$3, {...login.toJson(), 'aim': 'delete_account'});
      // Which server it is for counts too.
      await api.confirmLogin(login, const LoginAim.giveServer('s1'));
      expect(requests.last.$3, {
        ...login.toJson(),
        'aim': {'give_server': 's1'},
      });
      await api.deleteAccount(FreshSignIn(login.withoutTicket));
      expect(requests.last.$3, {
        'fresh_sign_in': {'attempt': 'a1', 'secret': 's1'},
      });
      answer = (request, _) => reply(request, 200, {'token': 'new'});
      expect(await api.tieAccount(login, password: 'pw'), 'new');
      expect(requests.last.$3, {...login.toJson(), 'password': 'pw'});
    });

    test('who is tied is read', () async {
      answer = (request, _) => reply(request, 200, {
        'tied_at': '2026-12-30T10:00:00Z',
        'is_last_host': false,
        'rests_at': null,
      });
      expect((await api.ownLogin())!.tiedAt, DateTime.utc(2026, 12, 30, 10));
      answer = (request, _) => reply(request, 200, [
        {
          'user_id': 'u1',
          'username': 'lou',
          'tied_at': '2026-12-30T10:00:00Z',
          'is_resting': true,
        },
      ]);
      expect((await api.tiedAccounts())!.single.isResting, isTrue);
      answer = (request, _) => reply(request, 404, {
        'error': {'code': 'no_login_service', 'message': 'There is none.'},
      });
      expect(await api.ownLogin(), isNull);
      expect(await api.tiedAccounts(), isNull);
    });

    for (final (status, code, problem) in [
      (401, 'login_service_ended', ApiProblem.loginEnded),
      (401, 'account_tied', ApiProblem.accountTied),
      (401, 'login_service_changed', ApiProblem.loginChanged),
      (401, 'session_resting', ApiProblem.resting),
      (403, 'sign_in_over', ApiProblem.loginOver),
      (403, 'no_account', ApiProblem.noAccount),
      (403, 'wrong_code', ApiProblem.hostCodeWrong),
      (403, 'someone_else', ApiProblem.someoneElse),
      (403, 'fresh_sign_in_needed', ApiProblem.loginNeeded),
      (409, 'username_taken', ApiProblem.usernameTaken),
      (409, 'login_has_account', ApiProblem.loginHasAccount),
      (503, 'login_service_down', ApiProblem.loginDown),
    ]) {
      test('the app knows $code', () async {
        final told = <ApiProblem>[];
        api
          ..token = 't'
          ..onSignedOut = told.add;
        answer = (request, _) => reply(request, status, {
          'error': {'code': code, 'message': 'Words.'},
        });
        await expectLater(
          api.me(),
          throwsA(
            isA<ApiException>().having((e) => e.problem, 'problem', problem),
          ),
        );
        expect(told, status == 401 ? [problem] : isEmpty);
      });
    }

    test('a late answer to an old token ends nothing', () async {
      final asked = Completer<void>();
      final goOn = Completer<void>();
      api
        ..token = 'old'
        ..onSignedOut = (_) => fail('The new one still works.');
      answer = (request, _) async {
        asked.complete();
        await goOn.future;
        await reply(request, 401, {
          'error': {'code': 'account_tied', 'message': 'Words.'},
        });
      };
      final me = expectLater(api.me(), throwsA(isA<ApiException>()));
      await asked.future;
      api.token = 'new';
      goOn.complete();
      await me;
    });
  });
}
