import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/security_keys/key_order.dart';

const _challenge = 'AAECAwQFBgcICQoLDA0ODw';

Json _toSign(String rpId) => {
  'rpId': rpId,
  'challenge': _challenge,
  'allowCredentials': [
    {'type': 'public-key', 'id': 'AQID'},
  ],
};

Json _toAdd(String rpId) => {
  'rp': {'id': rpId, 'name': 'Null9'},
  'user': {'id': 'BAUG', 'name': 'ann', 'displayName': 'Ann'},
  'challenge': _challenge,
  'pubKeyCredParams': [
    {'type': 'public-key', 'alg': -7},
  ],
};

void main() {
  final server = ServerAddress.parse('voice.example.org');
  Json clientData(KeyOrder order) =>
      jsonDecode(utf8.decode(order.clientData)) as Json;
  Matcher refuses(String part) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', contains(part)),
  );

  test('signs for the server that the app is connected to', () {
    final order = KeyOrder.toSign(server, _toSign('voice.example.org'));
    expect(order.rpId, 'voice.example.org');
    expect(order.credentials, [
      [1, 2, 3],
    ]);
    expect(clientData(order), {
      'type': 'webauthn.get',
      'challenge': _challenge,
      'origin': 'https://voice.example.org',
      'crossOrigin': false,
    });
  });

  test('adds a key for the server that the app is connected to', () {
    final order = KeyOrder.toAdd(
      ServerAddress.parse('voice.example.org:8443'),
      _toAdd('voice.example.org'),
    );
    expect(order.rpId, 'voice.example.org');
    expect(order.userId, [4, 5, 6]);
    expect(order.algorithms, [-7]);
    expect(clientData(order)['type'], 'webauthn.create');
    expect(clientData(order)['origin'], 'https://voice.example.org:8443');
  });

  test('refuses what is meant for another server', () {
    for (final other in [
      'other.example.org',
      // A browser would allow this one. Null9 has no use for it.
      'example.org',
      'a.voice.example.org',
      'voice.example.org.',
      '',
    ]) {
      final refused = refuses('another address');
      expect(() => KeyOrder.toSign(server, _toSign(other)), refused);
      expect(() => KeyOrder.toAdd(server, _toAdd(other)), refused);
    }
    expect(
      () => KeyOrder.toSign(server, _toSign('x')..remove('rpId')),
      refuses('another address'),
    );
  });

  test('refuses an address without a certificate for a name', () {
    for (final address in [
      'http://localhost:8080',
      'http://127.0.0.1',
      '192.0.2.7',
    ]) {
      final at = ServerAddress.parse(address);
      expect(at.keyName, isNull, reason: address);
      expect(
        () => KeyOrder.toSign(at, _toSign('localhost')),
        refuses('protected address'),
      );
    }
  });

  test('refuses what it does not understand', () {
    for (final change in <void Function(Json)>[
      (json) => json.remove('challenge'),
      (json) => json['challenge'] = 'AAEC',
      (json) => json['challenge'] = '?',
      (json) => json['allowCredentials'] = [1],
      (json) => json['allowCredentials'] = [
        {'id': ''},
      ],
    ]) {
      final json = _toSign('voice.example.org');
      change(json);
      expect(() => KeyOrder.toSign(server, json), refuses('Update Null9'));
    }
    final long = _toAdd('voice.example.org');
    (long['user'] as Json)['id'] = 'A' * 88;
    expect(() => KeyOrder.toAdd(server, long), refuses('Update Null9'));
  });

  test('writes an answer as WebAuthn has it', () {
    final toSign = KeyOrder.toSign(server, _toSign('voice.example.org'));
    final data = textFrom(toSign.clientData);
    expect(data, isNot(contains('=')));
    Uint8List bytes(int one) => Uint8List.fromList([one, 251, 255]);
    expect(
      KeyAnswer.signed(
        id: bytes(1),
        authenticatorData: bytes(2),
        signature: bytes(3),
        user: Uint8List(0),
      ).toJson(toSign),
      {
        'id': 'Afv_',
        'rawId': 'Afv_',
        'type': 'public-key',
        'response': {
          'clientDataJSON': data,
          'authenticatorData': 'Avv_',
          'signature': 'A_v_',
        },
      },
    );
    expect(
      KeyAnswer.added(
        id: bytes(1),
        attestation: bytes(2),
      ).toJson(toSign)['response'],
      {'clientDataJSON': data, 'attestationObject': 'Avv_'},
    );
  });
}
