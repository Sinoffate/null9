import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../permissions/http_permission_api.dart';
import '../permissions/models.dart';
import '../permissions/permission_api.dart';
import 'models.dart';
import 'null9_api.dart';
import 'server_address.dart';

class HttpNull9Api implements Null9Api {
  HttpNull9Api(this.address, {this.timeout = const Duration(seconds: 15)})
    : _client = HttpClient()..connectionTimeout = timeout;

  final ServerAddress address;
  final Duration timeout;
  final HttpClient _client;

  @override
  String? token;

  @override
  late final PermissionApi permissions = HttpPermissionApi(_ask);

  @override
  void Function()? onSignedOut;

  /// Far more than the server ever sends at once.
  static const _largestAnswer = 16 * 1024 * 1024;

  Future<Object?> _ask(
    String method,
    String path, {
    Json? body,
    Map<String, String>? query,
  }) async {
    final HttpClientResponse response;
    final String text;
    HttpClientRequest? request;
    try {
      (response, text) = await () async {
        final opened = await _client.openUrl(method, address.api(path, query));
        request = opened;
        // A redirect could carry the token to another server.
        opened.followRedirects = false;
        if (token case final token?) {
          opened.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          opened.headers.contentType = ContentType.json;
          opened.add(utf8.encode(jsonEncode(body)));
        }
        final response = await opened.close();
        return (response, await _read(response));
      }().timeout(timeout);
    } on TimeoutException {
      request?.abort();
      throw ApiException.offline;
    } on HandshakeException {
      throw const ApiException(
        ApiProblem.notNull9,
        'The connection to that server is not secure, so it was stopped.',
      );
    } on IOException {
      throw ApiException.offline;
    } on FormatException {
      throw ApiException.notNull9;
    }
    if (response.statusCode == HttpStatus.noContent) return null;
    final Object? answer;
    try {
      answer = jsonDecode(text);
    } on FormatException {
      // A proxy answers by itself when the server behind it is down.
      if (response.statusCode >= 500) throw ApiException.offline;
      throw ApiException.notNull9;
    }
    if (response.statusCode case >= 200 && < 300) return answer;
    if (answer case {
      'error':
          {'code': final String code, 'message': final String message} &&
          final Json error,
    }) {
      if (code == 'unauthorized' && token != null) onSignedOut?.call();
      throw ApiException(
        switch (code) {
          'unauthorized' => ApiProblem.signedOut,
          'forbidden' => ApiProblem.forbidden,
          'not_found' => ApiProblem.notFound,
          'too_many_requests' => ApiProblem.tooFast,
          'conflict' => ApiProblem.conflict,
          _ => ApiProblem.refused,
        },
        message,
        roleId: _idIn(error, 'role_id'),
        userId: _idIn(error, 'user_id'),
      );
    }
    throw ApiException.notNull9;
  }

  static String? _idIn(Json error, String name) => switch (error[name]) {
    final String id => id,
    _ => null,
  };

  static Future<String> _read(HttpClientResponse response) async {
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      bytes.add(part);
      if (bytes.length > _largestAnswer) throw ApiException.notNull9;
    }
    return utf8.decode(bytes.takeBytes());
  }

  static String get _deviceName => switch (Platform.operatingSystem) {
    'linux' => 'Linux',
    'windows' => 'Windows',
    'android' => 'Android',
    final other => other,
  };

  @override
  Future<SignedIn> signIn({
    required String username,
    required String password,
  }) => readAnswer(
    _ask(
      'POST',
      '/sign-in',
      body: {
        'username': username,
        'password': password,
        'device_name': _deviceName,
      },
    ),
    SignedIn.fromJson,
  );

  @override
  Future<SignedIn> register({
    required String invite,
    required String username,
    required String password,
    String? displayName,
  }) => readAnswer(
    _ask(
      'POST',
      '/register',
      body: {
        'invite': invite,
        'username': username,
        'password': password,
        'display_name': ?displayName,
        'device_name': _deviceName,
      },
    ),
    SignedIn.fromJson,
  );

  @override
  Future<void> signOut() => _ask('POST', '/sign-out');

  @override
  Future<Account> me() => readAnswer(_ask('GET', '/me'), Account.fromJson);

  @override
  Future<List<ServerSummary>> servers() =>
      readAnswers(_ask('GET', '/servers'), ServerSummary.fromJson);

  @override
  Future<ServerDetails> server(String serverId) =>
      readAnswer(_ask('GET', '/servers/$serverId'), ServerDetails.fromJson);

  @override
  Future<List<Member>> members(String serverId) async {
    const pageSize = 200;
    final all = <Member>[];
    while (true) {
      final page = await readAnswers(
        _ask(
          'GET',
          '/servers/$serverId/members',
          query: {if (all.isNotEmpty) 'after': all.last.id},
        ),
        Member.fromJson,
      );
      all.addAll(page);
      if (page.length < pageSize) return all;
    }
  }

  @override
  Future<ServerSummary> createServer(String name) => readAnswer(
    _ask('POST', '/servers', body: {'name': name}),
    ServerSummary.fromJson,
  );

  @override
  Future<String> createInvite(
    String serverId, {
    required int maxUses,
    required int expiresInHours,
    String? roleId,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/invites',
      body: {
        'max_uses': maxUses,
        'expires_in_hours': expiresInHours,
        'role_id': ?roleId,
      },
    ),
    (json) => json['code'] as String,
  );

  @override
  Future<String> acceptInvite(String code) => readAnswer(
    _ask('POST', '/invites/accept', body: {'code': code}),
    (json) => json['server_id'] as String,
  );

  @override
  Future<String> createChannel(
    String serverId, {
    required String name,
    required ChannelKind kind,
    String? groupId,
    List<PermissionOverride> overrides = const [],
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/channels',
      body: {
        'name': name,
        'kind': kind.name,
        'group_id': ?groupId,
        if (overrides.isNotEmpty)
          'overrides': [for (final entry in overrides) entry.toJson()],
      },
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<Message> message(String messageId) =>
      readAnswer(_ask('GET', '/messages/$messageId'), Message.fromJson);

  @override
  Future<MessagePage> messages(
    String channelId, {
    int? before,
    int? after,
    int? limit,
  }) => readAnswer(
    _ask(
      'GET',
      '/channels/$channelId/messages',
      query: {
        if (before != null) 'before': '$before',
        if (after != null) 'after': '$after',
        if (limit != null) 'limit': '$limit',
      },
    ),
    MessagePage.fromJson,
  );

  @override
  Future<MessagePage> replies(String rootId, {int? before, int? after}) =>
      readAnswer(
        _ask(
          'GET',
          '/messages/$rootId/replies',
          query: {
            if (before != null) 'before': '$before',
            if (after != null) 'after': '$after',
          },
        ),
        MessagePage.fromJson,
      );

  @override
  Future<MessagePage> search(String serverId, String query, {int? before}) =>
      readAnswer(
        _ask(
          'POST',
          '/servers/$serverId/search',
          body: {'query': query, 'before': ?before},
        ),
        MessagePage.fromJson,
      );

  @override
  Future<ThreadPage> threads(String serverId, {int? before}) => readAnswer(
    _ask(
      'GET',
      '/servers/$serverId/threads',
      query: {if (before != null) 'before': '$before'},
    ),
    ThreadPage.fromJson,
  );

  @override
  Future<void> follow(String rootId, {required bool isFollowing}) =>
      _ask('PUT', '/messages/$rootId/follow', body: {'following': isFollowing});

  @override
  Future<Message> send(
    String channelId, {
    required String body,
    required String nonce,
    String? threadRootId,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/messages',
      body: {'body': body, 'nonce': nonce, 'thread_root_id': ?threadRootId},
    ),
    Message.fromJson,
  );

  @override
  Future<Message> edit(String messageId, String body) => readAnswer(
    _ask('PATCH', '/messages/$messageId', body: {'body': body}),
    Message.fromJson,
  );

  @override
  Future<void> delete(String messageId) =>
      _ask('DELETE', '/messages/$messageId');

  @override
  Future<void> markRead(String channelId, int seq) =>
      _ask('PUT', '/channels/$channelId/read', body: {'seq': seq});

  @override
  Future<void> markThreadRead(String rootId, int seq) =>
      _ask('PUT', '/messages/$rootId/read', body: {'seq': seq});

  @override
  Future<CallGrant> joinCall(String channelId) =>
      readAnswer(_ask('POST', '/channels/$channelId/call'), CallGrant.fromJson);

  @override
  void close() => _client.close(force: true);
}
