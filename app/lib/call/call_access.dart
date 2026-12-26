import 'dart:convert';

import 'call_key_link.dart';

/// What someone typed was not enough to join a call. [message] is for the user.
class CallAccessException implements Exception {
  const CallAccessException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Everything needed to join one call.
///
/// Calls through a Null9 server agree on keys through [keys]. The test client has no such
/// server, so everyone in a test call types the same [testKey] instead.
class CallAccess {
  const CallAccess._({
    required this.server,
    required this.token,
    this.testKey,
    this.keys,
  });

  /// For a call through a Null9 server, which gave out [server] and [token].
  factory CallAccess.withCallKeys({
    required String server,
    required String token,
    required KeyChannel keys,
  }) =>
      CallAccess._(server: addressOf(server), token: token.trim(), keys: keys);

  /// Checks what was typed, and throws a [CallAccessException] if it is unusable.
  factory CallAccess.parse({
    required String server,
    required String token,
    required String testKey,
  }) {
    final address = addressOf(server);
    if (token.trim().isEmpty) {
      throw const CallAccessException('Enter a call token.');
    }
    if (testKey.trim().length < _shortestKey || !_plainText.hasMatch(testKey)) {
      throw const CallAccessException(
        'Enter a test key of at least $_shortestKey plain letters, numbers or '
        'symbols.',
      );
    }
    return CallAccess._(
      server: address,
      token: token.trim(),
      testKey: testKey.trim(),
    );
  }

  /// Checks the address of a media server.
  static String addressOf(String server) {
    final address = Uri.tryParse(server.trim());
    if (address == null || address.host.isEmpty || address.userInfo != '') {
      throw const CallAccessException(
        'Enter a server address like wss://calls.example.org.',
      );
    }
    final isProtected = address.scheme == 'wss';
    final isLocalTest =
        address.scheme == 'ws' && _thisMachine.contains(address.host);
    if (!isProtected && !isLocalTest) {
      throw const CallAccessException(
        'The server address must start with wss://.',
      );
    }
    return server.trim();
  }

  /// Who the token is for: `<user id>:<session id>`.
  String get identity {
    try {
      final claims = base64Url.normalize(token.split('.')[1]);
      return (jsonDecode(utf8.decode(base64Url.decode(claims))) as Map)['sub']
          as String;
    } on Object {
      throw const CallAccessException('The server gave a broken call token.');
    }
  }

  static const _shortestKey = 16;
  static const _thisMachine = {'localhost', '127.0.0.1', '::1'};

  // The kit keeps only the low byte of each character.
  static final _plainText = RegExp(r'^[\x20-\x7e]+$');

  final String server;
  final String token;

  /// One of these two is null.
  final String? testKey;
  final KeyChannel? keys;

  // The token and key are left out so that they cannot end up in a log.
  @override
  String toString() => 'CallAccess($server)';
}
