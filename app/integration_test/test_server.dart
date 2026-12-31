import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:null9/call/keys/api.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/whisper_agreement.dart';

/// A Null9 server made for these tests. The README says how.
final testServer = Platform.environment['NULL9_SERVER'] ?? '127.0.0.1:8080';
final testPassword = Platform.environment['NULL9_PASSWORD'] ?? '';

Future<dynamic> ask(
  String method,
  String path, {
  String? token,
  Object? body,
}) async {
  final client = HttpClient();
  final request = await client.openUrl(
    method,
    Uri.parse('http://$testServer/api/v1$path'),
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
    return ask(method, path, token: token, body: body);
  }
  if (response.statusCode >= 300) throw StateError('$method $path: $text');
  return text.isEmpty ? null : jsonDecode(text);
}

/// A new server with one voice channel, and an endless supply of people.
class TestCall {
  TestCall._(this._ann, this._server, this.channel);

  static Future<TestCall> create() async {
    final ann = await ask(
      'POST',
      '/sign-in',
      body: {'username': 'ann', 'password': testPassword},
    );
    final token = (ann as Map)['token'] as String;
    final server = await ask(
      'POST',
      '/servers',
      token: token,
      body: {'name': 'Test'},
    );
    final id = (server as Map)['id'] as String;
    final channel = await ask(
      'POST',
      '/servers/$id/channels',
      token: token,
      body: {'name': 'talk', 'kind': 'voice'},
    );
    return TestCall._(token, id, (channel as Map)['id'] as String);
  }

  /// The same call in another program. See [toJson].
  TestCall.from(Map<String, Object?> json)
    : this._(
        json['ann']! as String,
        json['server']! as String,
        json['channel']! as String,
      );

  Map<String, Object?> toJson() => {
    'ann': _ann,
    'server': _server,
    'channel': channel,
  };

  static int _names = 0;
  final String _ann;

  /// The token of the person who owns the server, and may do everything there.
  String get ownerToken => _ann;
  final String _server;
  String get server => _server;
  final String channel;

  /// Someone in [at], or in [channel].
  Future<TestPerson> person({String? at}) async {
    final invite = await ask(
      'POST',
      '/servers/$_server/invites',
      token: _ann,
      body: <String, Object?>{},
    );
    final account = await ask(
      'POST',
      '/register',
      body: {
        'invite': (invite as Map)['code'],
        'username': 'p${DateTime.now().microsecondsSinceEpoch}${_names++}',
        'password': 'long enough password',
      },
    );
    final token = (account as Map)['token'] as String;
    final person = TestPerson._(
      at ?? channel,
      token,
      (account['account'] as Map)['id'] as String,
    );
    await person.connect();
    return person;
  }

  /// What a moderator does to someone in the call in [from], or in [channel].
  Future<void> moderate(
    String method,
    String userId,
    String what, {
    String? from,
    Object? body,
  }) => ask(
    method,
    '/channels/${from ?? channel}/call/members/$userId/$what',
    token: _ann,
    body: body,
  );

  /// Makes another voice channel and gives its id.
  Future<String> anotherChannel() async {
    final made = await ask(
      'POST',
      '/servers/$_server/channels',
      token: _ann,
      body: {'name': 'attic', 'kind': 'voice'},
    );
    return (made as Map)['id'] as String;
  }

  Future<void> remove(TestPerson person) =>
      ask('DELETE', '/servers/$_server/members/${person.id}', token: _ann);
}

/// Someone who is signed in, with a live connection.
class TestPerson implements KeyChannel {
  TestPerson._(this.channelId, this.token, this.id);

  @override
  final String channelId;
  final String token;
  final String id;
  WebSocket? _socket;
  final _messages = StreamController<Map<String, Object?>>.broadcast(
    sync: true,
  );
  final _others = StreamController<Map<String, Object?>>.broadcast(sync: true);

  /// This person's choices about whispers never change here.
  @override
  Stream<void> get whisperChanges => const Stream.empty();
  final _reconnections = StreamController<void>.broadcast(sync: true);

  /// Everything that is not about the keys of the call.
  Stream<Map<String, Object?>> get others => _others.stream;

  @override
  Stream<Map<String, Object?>> get messages => _messages.stream;
  @override
  Stream<void> get reconnections => _reconnections.stream;
  @override
  void send(Map<String, Object?> message) => _socket?.add(jsonEncode(message));
  @override
  final devices = CallDevices();
  @override
  String nameOf(String userId) => 'someone';
  @override
  Stream<void> get nameChanges => const Stream.empty();
  final _disconnections = StreamController<void>.broadcast(sync: true);
  @override
  Stream<void> get disconnections => _disconnections.stream;
  @override
  bool get isConnected => _socket != null;

  /// The device keys that this person verified before, by user id.
  final verified = <String, String>{};
  @override
  DeviceTrust trustOf(String userId, String deviceKey) {
    if (verified[userId] == deviceKey) return DeviceTrust.verified;
    return verified.containsValue(deviceKey)
        ? DeviceTrust.wrongPerson
        : DeviceTrust.notVerified;
  }

  @override
  final whisperAnswers = WhisperAnswers();
  bool acceptsWhispers = true;
  @override
  bool acceptsWhispersFrom(String userId) => acceptsWhispers;
  @override
  Future<({String server, String token})> whisperAccess(
    String channelId,
  ) async {
    final grant =
        await ask('POST', '/channels/$channelId/whisper', token: token) as Map;
    return (server: grant['url'] as String, token: grant['token'] as String);
  }

  Future<void> connect() async {
    final next = _socket = await WebSocket.connect(
      'ws://$testServer/api/v1/live',
      headers: {'Authorization': 'Bearer $token'},
    );
    next.add(jsonEncode({'type': 'resume', 'cursors': <String, int>{}}));
    next.listen((text) {
      final message = jsonDecode(text as String) as Map<String, Object?>;
      final type = message['type']! as String;
      if (type.startsWith('call_') || type.startsWith('whisper_')) {
        _messages.add(message);
      } else {
        _others.add(message);
      }
    });
    _reconnections.add(null);
  }

  /// Acts as if the server had sent [message].
  void pretend(Map<String, Object?> message) =>
      _messages.add({...message, 'channel_id': channelId});

  /// Joins the keys of the call, but not the media server.
  Future<KeyAgreement> joinKeysOnly([CallDevice? device]) async {
    await loadCallKeyLibrary();
    final me = (await access()).identity;
    final keys = KeyAgreement(
      channelId: channelId,
      device: device ?? await devices.forCall(me),
      keys: MediaKeys(
        me: me,
        write: (_, _, _) async {},
        use: (_) async {},
        onFailed: () {},
      ),
      send: send,
      onChanged: () {},
    );
    messages.listen(keys.receive);
    return keys..join();
  }

  Future<void> disconnect() async {
    final old = _socket;
    _socket = null;
    _disconnections.add(null);
    await old?.close();
  }

  /// What a real app gets before it joins the call.
  Future<CallAccess> access() async {
    final grant = await ask('POST', '/channels/$channelId/call', token: token);
    return CallAccess.withCallKeys(
      server: (grant as Map)['url'] as String,
      token: grant['token'] as String,
      keys: this,
      askToShare: ({required withSound}) async {
        try {
          final place = await ask(
            'POST',
            '/channels/$channelId/share',
            token: token,
          );
          return (
            server: (place as Map)['url'] as String,
            token: place['token'] as String,
          );
        } on StateError {
          return null; // It has no keys right now.
        }
      },
    );
  }
}
