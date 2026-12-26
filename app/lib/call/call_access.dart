/// What someone typed was not enough to join a call. [message] is for the user.
class CallAccessException implements Exception {
  const CallAccessException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Everything needed to join one call.
///
/// The test key stands in for the call keys described in `docs/call-keys.md`.
/// Everyone in a test call types the same one, so it must not outlive the test
/// client.
class CallAccess {
  const CallAccess._({
    required this.server,
    required this.token,
    required this.testKey,
  });

  /// Checks what was typed, and throws a [CallAccessException] if it is unusable.
  factory CallAccess.parse({
    required String server,
    required String token,
    required String testKey,
  }) {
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
      server: server.trim(),
      token: token.trim(),
      testKey: testKey.trim(),
    );
  }

  static const _shortestKey = 16;
  static const _thisMachine = {'localhost', '127.0.0.1', '::1'};

  // The kit keeps only the low byte of each character.
  static final _plainText = RegExp(r'^[\x20-\x7e]+$');

  final String server;
  final String token;
  final String testKey;

  // The token and key are left out so that they cannot end up in a log.
  @override
  String toString() => 'CallAccess($server)';
}
