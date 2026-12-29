import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/certificates/certificate.dart';

import 'examples.dart';

void main() {
  test('finds the public key and the names in a certificate', () {
    for (final (name, kind, holder) in [
      ('p256', CardKeyKind.p256, 'Ann Example'),
      ('p384', CardKeyKind.p384, 'Bob'),
      ('rsa', CardKeyKind.rsa, ''),
      ('small', null, 'Small'),
      ('p521', null, 'Big'),
    ]) {
      final (certificate, publicKey) = example(name);
      expect(certificate.publicKey, publicKey, reason: name);
      expect(certificate.kind, kind, reason: name);
      expect(certificate.holder, holder);
      expect(certificate.issuer, holder);
    }
  });

  test('refuses what is not a certificate', () {
    final (_, publicKey) = example('p256');
    for (final wrong in [
      <int>[],
      [0x30],
      [0x30, 0],
      [0x30, 0x80, 0, 0],
      [0x30, 0x84, 0xff, 0xff, 0xff, 0xff],
      utf8.encode('not a certificate'),
      publicKey,
    ]) {
      final bytes = Uint8List.fromList(wrong);
      expect(() => CardCertificate.read(bytes), throwsFormatException);
      if (wrong != publicKey) expect(CardKeyKind.of(bytes), isNull);
    }
  });

  test('writes an ECDSA signature in full length', () {
    Uint8List der(List<int> r, List<int> s) => Uint8List.fromList([
      ...[0x30, r.length + s.length + 4],
      ...[0x02, r.length, ...r],
      ...[0x02, s.length, ...s],
    ]);
    // The first has a zero in front, as DER needs before a high bit. The second is short.
    final long = [0, ...List.filled(32, 0xff)];
    expect(CardKeyKind.p256.fixed(der(long, [5])), [
      ...List.filled(32, 0xff),
      ...List.filled(31, 0),
      5,
    ]);
    expect(CardKeyKind.p384.fixed(der([1], [2])), hasLength(96));
    final tooLong = [1, ...List.filled(32, 0xff)];
    expect(
      () => CardKeyKind.p256.fixed(der(tooLong, [5])),
      throwsFormatException,
    );
  });
}
