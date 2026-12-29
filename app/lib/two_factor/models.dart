import 'dart:typed_data';

import '../api/models.dart';
import '../api/server_address.dart';
import '../security_keys/key_order.dart' show textFrom;

/// How the second step at sign-in stands for an account.
class TwoFactorStatus {
  const TwoFactorStatus({
    required this.isAvailable,
    required this.isOn,
    required this.recoveryCodesLeft,
    required this.hasApp,
    this.canAddKeys = false,
    this.keys = const [],
    this.canAddCards = false,
    this.cards = const [],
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
      ],
      canAddCards = json['are_certificates_available'] as bool? ?? false,
      cards = [
        for (final card in json['certificates'] as List? ?? const [])
          SecurityKey.fromJson(card as Json),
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

  /// The same for certificates on smart cards.
  final bool canAddCards;
  final List<SecurityKey> cards;

  /// How many things the person has that can be the second step without a code.
  int get devices => keys.length + cards.length;
}

/// A security key, or a certificate on a smart card, that someone added to their account.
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

/// What a smart card has to sign. Everything but [challenge] is only to check and to find
/// the card: see `CardOrder`.
class CardChallenge {
  const CardChallenge({
    required this.id,
    required this.host,
    required this.accountId,
    required this.challenge,
    required this.keys,
  });

  CardChallenge.fromJson(Json json)
    : id = json['challenge_id'] as String,
      host = json['host'] as String,
      accountId = json['account_id'] as String,
      challenge = json['challenge'] as String,
      keys = {
        for (final key in (json['keys'] as List).cast<Json>())
          key['public_key_hash'] as String: key['id'] as String,
      };

  final String id;
  final String host;
  final String accountId;
  final String challenge;

  /// The hashes of the public keys that the account has, with their ids.
  final Map<String, String> keys;
}

/// What the server asks for after the right password.
class SecondStep {
  const SecondStep({required this.hasApp, this.key, this.card});

  /// An older server leaves it out, and knows only authenticator apps.
  static SecondStep? read(Object? json) {
    if (json is! Json) return null;
    return SecondStep(
      hasApp: json['has_app'] as bool,
      key: switch (json['security_key']) {
        final Json key => KeyChallenge.fromJson(key),
        _ => null,
      },
      card: switch (json['certificate']) {
        final Json card => CardChallenge.fromJson(card),
        _ => null,
      },
    );
  }

  final bool hasApp;
  final KeyChallenge? key;
  final CardChallenge? card;

  /// Whether a security key or a smart card will do.
  bool get takesDevice => key != null || card != null;
}

/// Shows that it is really the person: a code, or the answer of a security key
/// or a smart card.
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

class CardProof extends Proof {
  const CardProof(this.challengeId, this.certificateId, this.signature);

  final String challengeId;
  final String certificateId;
  final Uint8List signature;

  @override
  Json toJson() => {
    'certificate': {
      'challenge_id': challengeId,
      'certificate_id': certificateId,
      'signature': textFrom(signature),
    },
  };
}

/// The answer of a smart card that is new to the account. Only the public key of its
/// certificate leaves the device, because the rest often has the person's real name.
class NewCard {
  const NewCard(this.challengeId, this.publicKey, this.signature);

  final String challengeId;
  final Uint8List publicKey;
  final Uint8List signature;

  Json toJson() => {
    'challenge_id': challengeId,
    'public_key': textFrom(publicKey),
    'signature': textFrom(signature),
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
