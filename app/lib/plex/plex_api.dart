import 'dart:io';

import '../api/one_origin.dart';

/// Something did not work at Plex. [message] is for the person.
class PlexException implements Exception {
  const PlexException(this.message);

  final String message;
}

/// Plex no longer takes the token, because the person removed this device there or changed
/// their password.
class PlexSignedOut extends PlexException {
  const PlexSignedOut()
    : super('Plex signed this device out. Sign in to Plex again.');
}

/// Plex gave no answer. Trying again can help.
class PlexUnreachable extends PlexException {
  const PlexUnreachable()
    : super('Plex could not be reached. Check your connection and try again.');
}

/// A code that stands for one try to sign in.
typedef PlexPin = ({int id, String code, Duration lasts});

/// A Plex server that the person can use.
typedef PlexServer = ({
  /// Plex's own name for it, which never changes.
  String id,
  String name,
  bool isOwn,

  /// What this one server takes in place of the account's token.
  String token,

  /// Where it answers, all with HTTPS. Plex relays those in [relays], which is slower.
  List<Uri> addresses,
  List<Uri> relays,
});

/// Talks to Plex, and to nothing else.
class PlexApi {
  PlexApi({OneOrigin? origin})
    : _plex = origin ?? OneOrigin(Uri.parse('https://plex.tv'));

  final OneOrigin _plex;

  /// What Plex shows in the person's list of devices.
  static final _system = switch (Platform.operatingSystem) {
    'windows' => 'Windows',
    'android' => 'Android',
    _ => 'Linux',
  };

  static Map<String, String> _headers(String clientId, [String? token]) => {
    'X-Plex-Product': 'Null9',
    'X-Plex-Client-Identifier': clientId,
    'X-Plex-Platform': _system,
    'X-Plex-Device-Name': 'Null9 on $_system',
    'X-Plex-Token': ?token,
  };

  Future<PlexPin> makePin(String clientId) async {
    final answer = await _send(
      'POST',
      ['pins'],
      _headers(clientId),
      query: {'strong': 'true'},
    );
    if (answer.json
        case {
          'id': final int id,
          'code': final String code,
          'expiresIn': final int seconds,
        }
        when answer.status == 201 && code.isNotEmpty && seconds > 0) {
      return (id: id, code: code, lasts: Duration(seconds: seconds));
    }
    throw _strange;
  }

  /// Plex's own page, where the person signs in. Nothing is sent to it from here.
  static Uri signInPage(String clientId, String code) => Uri.parse(
    'https://app.plex.tv/auth#?${[
      for (final (key, value) in [('clientID', clientId), ('code', code), ('context[device][product]', 'Null9')]) '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value)}',
    ].join('&')}',
  );

  /// The token, or null while the person has not signed in yet.
  Future<String?> tokenFor(PlexPin pin, String clientId) async {
    final answer = await _send('GET', [
      'pins',
      '${pin.id}',
    ], _headers(clientId));
    if (answer.status == 404) {
      throw const PlexException(
        'That took too long, and Plex gave up waiting. Try again.',
      );
    }
    return switch (answer.json) {
      {'authToken': final String token}
          when answer.status == 200 && isToken(token) =>
        token,
      {'authToken': null || ''} when answer.status == 200 => null,
      _ => throw _strange,
    };
  }

  /// The servers that Plex lists for this account. One without a token of its own is left out,
  /// because the account's token must not go to a server of someone else.
  Future<List<PlexServer>> servers(String clientId, String token) async {
    final answer = await _send(
      'GET',
      ['resources'],
      _headers(clientId, token),
      query: {'includeHttps': '1', 'includeRelay': '1'},
    );
    if (answer.status == 401) throw const PlexSignedOut();
    final list = answer.json;
    if (answer.status != 200 || list is! List) throw _strange;
    return [
      for (final one in list)
        if (_server(one) case final server?
            when server.isOwn || server.token != token)
          server,
    ];
  }

  static PlexServer? _server(Object? one) {
    if (one
        case {
          'provides': final String provides,
          'clientIdentifier': final String id,
          'name': final String name,
          'accessToken': final String token,
          'connections': final List<Object?> connections,
        }
        when provides.split(',').contains('server') && isToken(token)) {
      List<Uri> found({required bool relayed}) => [
        for (final connection in connections)
          if (connection case {'uri': final String text}
              when (connection['relay'] == true) == relayed)
            ?_https(text),
      ];
      return (
        id: id,
        name: name,
        isOwn: one['owned'] == true,
        token: token,
        addresses: found(relayed: false),
        relays: found(relayed: true),
      );
    }
    return null;
  }

  static Uri? _https(String text) {
    final uri = Uri.tryParse(text);
    return uri != null &&
            uri.isScheme('https') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty &&
            (uri.path.isEmpty || uri.path == '/') &&
            !uri.hasQuery &&
            !uri.hasFragment
        ? Uri(scheme: 'https', host: uri.host, port: uri.port)
        : null;
  }

  /// Whether [text] can be sent as a token. Plex does not say how one looks.
  static bool isToken(String text) =>
      text.length <= 8192 && RegExp(r'^[\x21-\x7E]+$').hasMatch(text);

  Future<OriginAnswer> _send(
    String method,
    List<String> path,
    Map<String, String> headers, {
    Map<String, String> query = const {},
  }) async {
    try {
      return await _plex.send(
        method,
        ['api', 'v2', ...path],
        query: query,
        headers: headers,
      );
    } on OriginException {
      throw const PlexUnreachable();
    }
  }

  static const _strange = PlexException(
    'Plex gave an answer that Null9 does not understand. Try again later.',
  );
}
