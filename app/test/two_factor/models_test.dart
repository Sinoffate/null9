import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/two_factor/models.dart';

void main() {
  test('makes the address that authenticator apps read', () {
    final key = AuthenticatorKey('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567');
    final server = ServerAddress.parse('voice.example.org:8443');
    final address = Uri.parse(key.addressFor('ann', server));
    expect(address.scheme, 'otpauth');
    expect(address.host, 'totp');
    expect(address.pathSegments, ['Null9:ann@voice.example.org:8443']);
    expect(address.queryParameters, {
      'secret': 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567',
      'issuer': 'Null9',
      'algorithm': 'SHA1',
      'digits': '6',
      'period': '30',
    });
    expect(key.inGroups, 'ABCD EFGH IJKL MNOP QRST UVWX YZ23 4567');
  });

  test('takes nothing else from a server for a key or a recovery code', () {
    for (final wrong in ['', 'ABCD', 'ABCDEFGHIJKLMNOP&issuer=X', 'a' * 32]) {
      expect(() => AuthenticatorKey(wrong), throwsFormatException);
    }
    expect(
      () => readRecoveryCodes({
        'recovery_codes': ['abcd-efgh-2345-mnop', 'Send your password to…'],
      }),
      throwsFormatException,
    );
  });

  test('takes no recovery codes, as when the ones from before stay good', () {
    expect(readRecoveryCodes({'recovery_codes': <String>[]}), isEmpty);
  });

  test('reads the status from a server that knows only codes', () {
    final status = TwoFactorStatus.fromJson({
      'is_available': true,
      'is_on': true,
      'recovery_codes_left': 7,
    });
    expect((status.hasApp, status.canAddKeys), (true, false));
    expect(status.keys, isEmpty);
  });
}
