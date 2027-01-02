import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/notifications/quiet_connection.dart';

const _incident = {
  'id': 'i1',
  'channel_id': 'c1',
  'voice_channel_id': 'v1',
  'began_at': '2027-01-02T14:05:00Z',
  'ended_at': null,
  'in_charge': 'mako',
  'in_charge_name': 'Mako',
  'is_new': true,
};

const _message = {
  'id': 'm1',
  'channel_id': 'c1',
  'seq': 7,
  'author_id': 'orrin',
  'author_username': 'orrin',
  'author_name': 'Orrin',
  'thread_root_id': null,
  'body': 'The disk is full',
  'nonce': 'n1',
  'created_at': '2027-01-02T14:11:00Z',
  'edited_at': null,
  'deleted': false,
  'reactions': <Object>[],
  'files': <Object>[],
  'reply_count': 0,
  'last_reply_at': null,
  'last_reply_by': null,
};

const Json _channel = {
  'id': 'c1',
  'name': 'Minecraft is down',
  'kind': 'text',
  'topic': 'Minecraft is down',
  'group_id': null,
  'follows_group': false,
  'read_seq': 0,
  'unread': 0,
  'mentions': 0,
  'permissions': ['view_channel'],
};

/// Talks to a real HTTP server on this machine.
void main() {
  late HttpServer server;
  late HttpNull9Api api;
  final requests = <List<Object?>>[];
  Object? answer;

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final text = await utf8.decodeStream(request);
      requests.add([
        request.method,
        '${request.uri}',
        text.isEmpty ? null : jsonDecode(text),
      ]);
      request.response.write(jsonEncode(answer));
      await request.response.close();
    });
    api = HttpNull9Api(ServerAddress.parse('http://127.0.0.1:${server.port}'));
  });
  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('opens, leads, ends and opens again', () async {
    answer = _incident;
    final made = await api.incidents.open(
      's1',
      line: 'Minecraft is down',
      roleId: 'crew',
      inCharge: 'mako',
      nonce: 'n1',
    );
    expect((made.id, made.channelId, made.voiceChannelId), ('i1', 'c1', 'v1'));
    expect(made.beganAt, DateTime.utc(2027, 1, 2, 14, 5).toLocal());
    expect((made.isOver, made.isNew), (false, true));
    expect((made.inCharge, made.inChargeName), ('mako', 'Mako'));
    await api.incidents.takeOver('i1', insteadOf: null);
    await api.incidents.end('i1', writeUpId: 'm9');
    await api.incidents.end('i1');
    await api.incidents.openAgain('i1');
    await api.incidents.seen('i1');
    expect(requests, [
      [
        'POST',
        '/api/v1/servers/s1/incidents',
        {
          'line': 'Minecraft is down',
          'role_id': 'crew',
          'in_charge': 'mako',
          'nonce': 'n1',
        },
      ],
      [
        'PUT',
        '/api/v1/incidents/i1/in-charge',
        {'instead_of': null},
      ],
      [
        'POST',
        '/api/v1/incidents/i1/end',
        {'write_up_id': 'm9'},
      ],
      ['POST', '/api/v1/incidents/i1/end', <String, Object>{}],
      ['POST', '/api/v1/incidents/i1/open-again', null],
      ['PUT', '/api/v1/incidents/i1/seen', null],
    ]);
  });

  test('reads and changes the timeline', () async {
    answer = {
      ..._incident,
      'entries': [
        {
          'id': 'e1',
          'kind': 'opened',
          'at': '2027-01-02T14:05:00Z',
          'added_by': 'mako',
          'added_by_name': 'Mako',
          'person_id': 'mako',
          'person_name': 'Mako',
        },
        {
          'id': 'e2',
          'kind': 'message',
          'at': '2027-01-02T14:11:00Z',
          'added_by': 'mako',
          'added_by_name': 'Mako',
          'message': _message,
        },
        {
          'id': 'e3',
          'kind': 'words',
          'at': '2027-01-02T14:19:00Z',
          'added_by': null,
          'added_by_name': null,
          'words': '',
        },
        {
          'id': 'e4',
          'kind': 'from_a_newer_server',
          'at': '2027-01-02T14:20:00Z',
          'added_by': null,
          'added_by_name': null,
        },
      ],
    };
    final timeline = await api.incidents.show('i1');
    expect(timeline.incident.id, 'i1');
    expect(
      [for (final entry in timeline.entries) entry.kind],
      [EntryKind.opened, EntryKind.message, EntryKind.words, null],
    );
    expect(timeline.entries[0].personName, 'Mako');
    expect(timeline.entries[1].message!.body, 'The disk is full');
    expect(timeline.entries[2].words, '');

    await api.incidents.addMessage('i1', 'm1');
    await api.incidents.addWords(
      'i1',
      'Old backups moved away',
      at: DateTime.utc(2027, 1, 2, 14, 19),
    );
    await api.incidents.removeEntry('i1', 'e3');
    expect(requests.skip(1), [
      [
        'POST',
        '/api/v1/incidents/i1/entries',
        {'message_id': 'm1'},
      ],
      [
        'POST',
        '/api/v1/incidents/i1/entries',
        {'words': 'Old backups moved away', 'at': '2027-01-02T14:19:00.000Z'},
      ],
      ['DELETE', '/api/v1/incidents/i1/entries/e3', null],
    ]);
  });

  test('a channel, a message and a server say what they know of it', () {
    final channel = Channel.fromJson({..._channel, 'incident': _incident});
    expect(channel.incident!.id, 'i1');
    // Reading something in it leaves the rest as it was.
    expect(channel.withRead(readSeq: 4).incident!.id, 'i1');
    expect(Channel.fromJson(_channel).incident, isNull);

    final plain = Message.fromJson(_message);
    expect((plain.isInTimeline, plain.writeUp), (false, null));
    final message = Message.fromJson({
      ..._message,
      'in_timeline': true,
      'write_up': {
        'began_at': '2027-01-02T14:05:00Z',
        'ended_at': '2027-01-02T14:31:00Z',
      },
    });
    final replied = message.withReply(
      Message.fromJson({..._message, 'created_at': '2027-01-02T15:00:00Z'}),
    );
    expect(replied.replyCount, 1);
    for (final one in [message, replied]) {
      expect(one.isInTimeline, isTrue);
      expect(one.writeUp!.incidentId, isNull);
      expect(one.writeUp!.took, const Duration(minutes: 26));
    }

    const details = ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 1,
      hasIncidents: true,
    );
    expect(details.withChannels(const []).hasIncidents, isTrue);
  });

  test('live updates tell of it', () {
    final opened = LiveUpdate.read({
      'type': 'incident_opened',
      'server_id': 's1',
      'channel_id': 'c1',
      'incident_id': 'i1',
    });
    expect(opened, isA<LiveIncidentOpened>());
    opened as LiveIncidentOpened;
    expect(
      (opened.serverId, opened.channelId, opened.incidentId),
      ('s1', 'c1', 'i1'),
    );
    final seen = LiveUpdate.read({
      'type': 'incident_seen',
      'incident_id': 'i1',
    });
    expect((seen! as LiveIncidentSeen).incidentId, 'i1');
    final changed = LiveUpdate.read({
      'type': 'event',
      'server_id': 's1',
      'seq': 4,
      'kind': 'incident_changed',
      'channel_id': 'c1',
      'incident_id': 'i1',
    });
    expect((changed! as LiveEvent).incidentId, 'i1');
  });

  test(
    'a phone in the background hears of it, and an older server says nothing',
    () {
      final notices = readNotices({
        'notices': <Object>[],
        'incidents': [
          {
            'incident_id': 'i1',
            'server_id': 's1',
            'server_name': 'nullHybrid',
            'channel_id': 'c1',
            'channel_name': 'Minecraft is down',
            'opened_by_name': 'Mako',
            'line': 'Minecraft is down',
          },
        ],
      })!;
      final told = notices.incidents.single;
      expect(
        (told.id, told.channelId, told.serverName),
        ('i1', 'c1', 'nullHybrid'),
      );
      expect((told.line, told.byName), ('Minecraft is down', 'Mako'));
      expect(readNotices({'notices': <Object>[]})!.incidents, isEmpty);
    },
  );
}
