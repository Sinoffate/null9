import '../api/models.dart';
import '../api/server_address.dart';

/// How the second step at sign-in stands for an account.
class TwoFactorStatus {
  const TwoFactorStatus({
    required this.isAvailable,
    required this.isOn,
    required this.recoveryCodesLeft,
    required this.hasApp,
    this.canAddKeys = false,
    this.keys = const [],
  });

  TwoFactorStatus.fromJson(Json json)
    : isAvailable = json['is_available'] as bool,
      isOn = json['is_on'] as bool,
      recoveryCodesLeft = json['recovery_codes_left'] as int,
      // An older server knows only authenticator apps.
      hasApp = json['has_app'] as bool? ?? json['is_on'] as bool,
      canAddKeys = json['are_security_keys_available'] as bool? ?? false,
      keys = [
        for (final key in json['security_keys'] as List? ?? const [])
          SecurityKey.fromJson(key as Json),
      ];

  /// Whether the server can check codes from an authenticator app.
  final bool isAvailable;

  /// Whether signing in takes a second step of any kind.
  final bool isOn;
  final int recoveryCodesLeft;

  /// Whether an authenticator app can be that step.
  final bool hasApp;

  /// Whether the server can check security keys.
  final bool canAddKeys;
  final List<SecurityKey> keys;
}

/// A security key that someone added to their account.
class SecurityKey {
  const SecurityKey({
    required this.id,
    required this.name,
    required this.addedAt,
    this.usedAt,
  });

  SecurityKey.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      addedAt = DateTime.parse(json['created_at'] as String),
      usedAt = switch (json['last_used_at']) {
        final String time => DateTime.parse(time),
        _ => null,
      };

  final String id;
  final String name;
  final DateTime addedAt;
  final DateTime? usedAt;
}

/// What a security key has to answer. [publicKey] is as in WebAuthn.
class KeyChallenge {
  const KeyChallenge(this.id, this.publicKey);

  KeyChallenge.fromJson(Json json)
    : this(json['challenge_id'] as String, json['publicKey'] as Json);

  final String id;
  final Json publicKey;
}

/// What the server asks for after the right password.
class SecondStep {
  const SecondStep({required this.hasApp, this.key});

  /// An older server leaves it out, and knows only authenticator apps.
  static SecondStep? read(Object? json) {
    if (json is! Json) return null;
    return SecondStep(
      hasApp: json['has_app'] as bool,
      key: switch (json['security_key']) {
        final Json key => KeyChallenge.fromJson(key),
        _ => null,
      },
    );
  }

  final bool hasApp;
  final KeyChallenge? key;
}

/// Shows that it is really the person: a code, or the answer of a security key.
sealed class Proof {
  const Proof();

  Json toJson();
}

/// From an authenticator app, or a recovery code.
class CodeProof extends Proof {
  const CodeProof(this.code);

  final String code;

  @override
  Json toJson() => {'code': code};
}

class KeyProof extends Proof {
  const KeyProof(this.challengeId, this.credential);

  final String challengeId;
  final Json credential;

  @override
  Json toJson() => {
    'security_key': {'challenge_id': challengeId, 'credential': credential},
  };
}

/// What an authenticator app needs to make codes. A secret.
class AuthenticatorKey {
  /// Throws a [FormatException] if no authenticator app could take it.
  AuthenticatorKey(this._base32) {
    if (!RegExp(r'^[A-Z2-7]{16,128}$').hasMatch(_base32)) {
      throw const FormatException('Not a key');
    }
  }

  AuthenticatorKey.fromJson(Json json) : this(json['key'] as String);

  final String _base32;

  /// In groups of four, to type or paste. Authenticator apps ignore the spaces.
  String get inGroups =>
      RegExp('.{1,4}').allMatches(_base32).map((part) => part[0]).join(' ');

  /// The address that authenticator apps read from a QR code. It names the server too,
  /// for someone with accounts on several.
  String addressFor(String username, ServerAddress server) {
    final account = Uri.encodeComponent('$username@$server');
    return 'otpauth://totp/Null9:$account'
        '?secret=$_base32&issuer=Null9&algorithm=SHA1&digits=6&period=30';
  }
}

/// The new recovery codes. None if the account had a second step already, because then the
/// ones from before stay good.
List<String> readRecoveryCodes(Json json) {
  final codes = (json['recovery_codes'] as List).cast<String>().toList();
  if (codes.any((code) => !_recoveryCode.hasMatch(code))) {
    throw const FormatException('Not recovery codes');
  }
  return codes;
}

final _recoveryCode = RegExp(r'^[a-z2-7-]{10,40}$');
