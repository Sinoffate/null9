// The app's half of the call keys against a real Null9 server. The README says how to
// run it.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/media_keys.dart';

final _server = Platform.environment['NULL9_SERVER'] ?? '127.0.0.1:8080';
final _password = Platform.environment['NULL9_PASSWORD'] ?? '';

Future<dynamic> _ask(
  String method,
  String path, {
  String? token,
  Object? body,
}) async {
  final client = HttpClient();
  final request = await client.openUrl(
    method,
    Uri.parse('http://$_server/api/v1$path'),
  );
  if (token != null) request.headers.set('Authorization', 'Bearer $token');
  if (body != null) {
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
  }
  final response = await request.close();
  final text = await utf8.decodeStream(response);
  client.close();
  if (response.statusCode == HttpStatus.tooManyRequests) {
    await Future<void>.delayed(const Duration(seconds: 2));
    return _ask(method, path, token: token, body: body);
  }
  if (response.statusCode >= 300) throw StateError('$method $path: $text');
  return text.isEmpty ? null : jsonDecode(text);
}

/// One person with a real connection and real keys.
class _Person {
  _Person(this.token, this.id, this.me, String channel)
    : device = CallDevice(identity: me) {
    keys = KeyAgreement(
      channelId: channel,
      device: device,
      keys: media = MediaKeys(
        me: me,
        write: (sender, slot, key) async =>
            slots[(sender, slot)] = Uint8List.fromList(key),
        use: (slot) async => sending = slot,
        onFailed: () => fail('A key was refused'),
      ),
      send: (message) {
        said.add(message['type']! as String);
        socket?.add(jsonEncode(message));
      },
      onChanged: () {
        phases.add(keys.phase);
        // As if a receiver for each of them were there at once.
        for (final member in keys.members) {
          if (heardFrom.add(member.identity)) {
            unawaited(media.place(member.identity, member.identity));
          }
        }
      },
    );
  }

  static Future<_Person> enter(
    Map<String, dynamic> account,
    String channel,
  ) async {
    final token = account['token'] as String;
    final id = (account['account'] as Map)['id'] as String;
    final sessions = await _ask('GET', '/me/sessions', token: token) as List;
    final session = sessions.singleWhere((s) => (s as Map)['current'] == true);
    final person = _Person(token, id, '$id:${(session as Map)['id']}', channel);
    await person.connect();
    return person;
  }

  final String token;
  final String id;
  final String me;
  final CallDevice device;
  late final KeyAgreement keys;
  late final MediaKeys media;
  final slots = <(String, int), Uint8List>{};
  late final heardFrom = {me};
  final said = <String>[];
  final heard = <String>[];
  final phases = <KeyPhase>[];
  int? sending;
  Object? groupId;
  WebSocket? socket;

  Future<void> connect() async {
    final next = await WebSocket.connect(
      'ws://$_server/api/v1/live',
      headers: {'Authorization': 'Bearer $token'},
    );
    next.add(jsonEncode({'type': 'resume', 'cursors': <String, int>{}}));
    next.listen((text) {
      final message = jsonDecode(text as String) as Map<String, Object?>;
      final type = message['type']! as String;
      if (!type.startsWith('call_')) return;
      heard.add('$type ${message['reason'] ?? message['code'] ?? ''}'.trim());
      groupId = message['group_id'] ?? groupId;
      keys.receive(message);
    });
    socket = next;
  }

  Future<void> disconnect() async {
    await socket!.close();
    socket = null;
  }

  @override
  String toString() =>
      '${keys.phase.name} ${keys.members.length} people, slot $sending, '
      'said $said, heard $heard';
}

Future<void> _until(List<_Person> all, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail(all.join('\n'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Whether everyone is in one group and can hear everyone, with the newest key.
bool _together(List<_Person> all) {
  final code = '${all.first.keys.code}';
  return all.every((person) {
    final slot = person.sending;
    final key = person.slots[(person.me, slot ?? -1)];
    return person.keys.phase == KeyPhase.ready &&
        '${person.keys.code}' == code &&
        person.keys.members.length == all.length &&
        key != null &&
        slot == all.first.sending &&
        all.every((other) => '${other.slots[(person.me, slot!)]}' == '$key');
  });
}

void main() {
  late Map<String, dynamic> ann;
  late String server;
  late String channel;
  late List<_Person> people;
  var names = 0;

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadCallKeyLibrary);

  Future<Map<String, dynamic>> account() async {
    final invite = await _ask(
      'POST',
      '/servers/$server/invites',
      token: ann['token'] as String,
      body: <String, Object?>{},
    );
    return await _ask(
      'POST',
      '/register',
      body: {
        'invite': (invite as Map)['code'],
        'username': 'p${DateTime.now().microsecondsSinceEpoch}${names++}',
        'password': 'long enough password',
      },
    ) as Map<String, dynamic>;
  }

  Future<_Person> person() async {
    final one = await _Person.enter(await account(), channel);
    people.add(one);
    return one;
  }

  setUp(() async {
    people = [];
    ann = await _ask(
      'POST',
      '/sign-in',
      body: {'username': 'ann', 'password': _password},
    );
    final token = ann['token'] as String;
    server =
        (await _ask('POST', '/servers', token: token, body: {'name': 'Test'})
                as Map)['id']
            as String;
    channel =
        (await _ask(
              'POST',
              '/servers/$server/channels',
              token: token,
              body: {'name': 'talk', 'kind': 'voice'},
            ) as Map)['id']
            as String;
  });

  tearDown(() async {
    for (final one in people) {
      one.keys.leave();
      await one.socket?.close();
    }
  });

  test(
    'people who join one by one share keys, and leaving changes them',
    () async {
      final a = await person();
      a.keys.join();
      await _until(people, () => _together([a]));
      final b = await person();
      b.keys.join();
      await _until(people, () => _together([a, b]));
      final c = await person();
      c.keys.join();
      await _until(people, () => _together([a, b, c]));

      final before = a.sending;
      c.keys.leave();
      await _until(people, () => _together([a, b]) && a.sending != before);
      expect(c.slots[(a.me, a.sending!)], isNull);
    },
  );

  test('eight people who join at the same moment', () async {
    for (var i = 0; i < 8; i++) {
      await person();
    }
    for (final one in people) {
      one.keys.join();
    }
    await _until(people, () => _together(people));
  });

  test('a lost connection carries on in the same group', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    await b.disconnect();
    await b.connect();
    b.phases.clear();
    b.keys.reconnected();
    await _until(people, () => b.heard.contains('call_resumed'));
    expect(b.phases, isEmpty);
    expect(_together(people), isTrue);
  });

  test('a change missed while away is caught up with', () async {
    final a = await person();
    final b = await person();
    final c = await person();
    for (final one in people) {
      one.keys.join();
    }
    await _until(people, () => _together(people));
    await b.disconnect();
    c.keys.leave();
    await _until(people, () => a.keys.members.length == 2);
    await b.connect();
    b.keys.reconnected();
    await _until(people, () => _together([a, b]));
  });

  test('someone who is out of step joins again', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    b.keys.receive({
      'type': 'call_commit',
      'channel_id': channel,
      'group_id': b.groupId,
      'epoch': 50,
      'commit': base64Encode([1, 2, 3]),
    });
    expect(b.keys.phase, KeyPhase.joining);
    await _until(people, () => _together(people));
  });

  test('someone who is removed from the server has to stop', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    await _ask(
      'DELETE',
      '/servers/$server/members/${b.id}',
      token: ann['token'] as String,
    );
    await _until(people, () => b.keys.phase == KeyPhase.ended);
    await _until(people, () => _together([a]));
  });
}
