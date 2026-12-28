import '../api/models.dart';
import '../api/server_address.dart';

/// How the second step at sign-in stands for an account.
class TwoFactorStatus {
  const TwoFactorStatus({
    required this.isAvailable,
    required this.isOn,
    required this.recoveryCodesLeft,
  });

  TwoFactorStatus.fromJson(Json json)
    : isAvailable = json['is_available'] as bool,
      isOn = json['is_on'] as bool,
      recoveryCodesLeft = json['recovery_codes_left'] as int;

  /// Whether the server can check codes from an authenticator app.
  final bool isAvailable;
  final bool isOn;
  final int recoveryCodesLeft;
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

List<String> readRecoveryCodes(Json json) {
  final codes = (json['recovery_codes'] as List).cast<String>().toList();
  if (codes.isEmpty || codes.any((code) => !_recoveryCode.hasMatch(code))) {
    throw const FormatException('Not recovery codes');
  }
  return codes;
}

final _recoveryCode = RegExp(r'^[a-z2-7-]{10,40}$');
