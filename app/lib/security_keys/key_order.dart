import 'dart:convert';
import 'dart:typed_data';

import '../api/models.dart';
import '../api/server_address.dart';

/// What a security key is asked to do, for one server only.
///
/// A key signs for the name that the app gives it. So that name always comes from the
/// address that the app is connected to, and never from what the server says. Otherwise a
/// harmful server could pass on what another one asks, and sign in there. A browser sees to
/// this for websites.
class KeyOrder {
  KeyOrder._({
    required this.isNew,
    required this.rpId,
    required this.clientData,
    required this.credentials,
    this.algorithms = const [],
    this.userId,
    this.userName = '',
    this.displayName = '',
  });

  /// To sign in, or to change something. Takes the `publicKey` of the server. Throws a
  /// [FormatException] with a message for the person if no key may answer it.
  factory KeyOrder.toSign(ServerAddress server, Json publicKey) => _read(() {
    final rpId = _rpId(server, publicKey['rpId']);
    return KeyOrder._(
      isNew: false,
      rpId: rpId,
      clientData: _clientData('webauthn.get', server, publicKey),
      credentials: _credentials(publicKey['allowCredentials']),
    );
  });

  /// To add a key.
  factory KeyOrder.toAdd(ServerAddress server, Json publicKey) => _read(() {
    final rpId = _rpId(server, (publicKey['rp'] as Json)['id']);
    final user = publicKey['user'] as Json;
    final id = bytesFrom(user['id'] as String);
    // A key can hold no longer one.
    if (id.isEmpty || id.length > 64) throw const FormatException();
    return KeyOrder._(
      isNew: true,
      rpId: rpId,
      clientData: _clientData('webauthn.create', server, publicKey),
      credentials: _credentials(publicKey['excludeCredentials']),
      algorithms: [
        for (final kind in publicKey['pubKeyCredParams'] as List)
          (kind as Json)['alg'] as int,
      ],
      userId: id,
      userName: user['name'] as String,
      displayName: user['displayName'] as String,
    );
  });

  static KeyOrder _read(KeyOrder Function() read) {
    try {
      return read();
    } on TypeError {
      throw const FormatException(_notUnderstood);
    } on FormatException catch (error) {
      if (error is _Refused) rethrow;
      throw const FormatException(_notUnderstood);
    }
  }

  static const _notUnderstood =
      'The server asked for the security key in a way that Null9 does not know. '
      'Update Null9.';

  static String _rpId(ServerAddress server, Object? named) {
    final name = server.keyName;
    if (name == null) {
      throw const _Refused(
        'Security keys work only with a server that has a name and a protected '
        'address, such as voice.example.org.',
      );
    }
    if (named != name) {
      throw _Refused(
        'This server asked for a security key of another address. Your key was '
        'not used. Check that $server is the address that you were given.',
      );
    }
    return name;
  }

  static Uint8List _clientData(
    String type,
    ServerAddress server,
    Json publicKey,
  ) {
    final challenge = bytesFrom(publicKey['challenge'] as String);
    // The least that WebAuthn allows.
    if (challenge.length < 16) throw const FormatException();
    return utf8.encode(
      jsonEncode({
        'type': type,
        'challenge': textFrom(challenge),
        'origin': server.origin,
        'crossOrigin': false,
      }),
    );
  }

  static List<Uint8List> _credentials(Object? list) {
    final ids = [
      for (final one in list as List? ?? const [])
        bytesFrom((one as Json)['id'] as String),
    ];
    // The most that WebAuthn allows.
    if (ids.any((id) => id.isEmpty || id.length > 1023)) {
      throw const FormatException();
    }
    return ids;
  }

  final bool isNew;

  /// The name that the key signs for.
  final String rpId;

  /// What the key signs, apart from its own words.
  final Uint8List clientData;

  /// The keys that may answer. For a new key, those that the account has already.
  final List<Uint8List> credentials;

  /// The numbers of the signature kinds that the server can check, the best first.
  final List<int> algorithms;
  final Uint8List? userId;
  final String userName;
  final String displayName;
}

class _Refused extends FormatException {
  const _Refused(super.message);
}

/// What a security key answered.
class KeyAnswer {
  /// Of a new key.
  const KeyAnswer.added({required this.id, required Uint8List attestation})
    : _first = attestation,
      _signature = null,
      _user = null;

  const KeyAnswer.signed({
    required this.id,
    required Uint8List authenticatorData,
    required Uint8List this._signature,
    this._user,
  }) : _first = authenticatorData;

  final Uint8List id;
  final Uint8List _first;
  final Uint8List? _signature;
  final Uint8List? _user;

  /// The `credential` that the server takes.
  Json toJson(KeyOrder order) => {
    'id': textFrom(id),
    'rawId': textFrom(id),
    'type': 'public-key',
    'response': {
      'clientDataJSON': textFrom(order.clientData),
      if (_signature case final signature?) ...{
        'authenticatorData': textFrom(_first),
        'signature': textFrom(signature),
        if (_user case final user? when user.isNotEmpty)
          'userHandle': textFrom(user),
      } else
        'attestationObject': textFrom(_first),
    },
  };
}

/// Base64url without padding, as in WebAuthn.
String textFrom(Uint8List bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List bytesFrom(String text) => base64Url.decode(base64Url.normalize(text));
