import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/certificate.dart';
import 'package:null9/security_keys/key_order.dart' show textFrom;
import 'package:null9/two_factor/models.dart';

import 'examples.dart';

CardChallenge challenge({
  String host = 'voice.example.org',
  String account = '00000000-0000-0000-0000-000000000001',
  int length = 32,
  Map<String, String> keys = const {},
}) => CardChallenge(
  id: 'c',
  host: host,
  accountId: account,
  challenge: textFrom(Uint8List.fromList(List.generate(length, (i) => i))),
  keys: keys,
);

String hashOf(CardCertificate one) =>
    textFrom(Uint8List.fromList(sha256.convert(one.publicKey).bytes));

Matcher problem(CardProblem problem) =>
    throwsA(isA<CardException>().having((e) => e.problem, 'problem', problem));

void main() {
  final server = ServerAddress.parse('voice.example.org');
  Matcher refuses(String part) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', contains(part)),
  );

  test('the message is the one in docs/server-api.md', () {
    final order = CardOrder(server, challenge(), CardPurpose.signIn);
    final message = order.message(utf8.encode('key'));
    expect(message, hasLength(127));
    expect(
      '${sha256.convert(message)}',
      'c1f85605dd2b4132114bd17444dd08b1a7703d9e9c270b578a331382cc2f0ce8',
    );
  });

  test('the message says what it is for', () {
    for (final (purpose, number) in [
      (CardPurpose.signIn, 1),
      (CardPurpose.change, 2),
      (CardPurpose.add, 3),
      (CardPurpose.updateServer, 4),
      (CardPurpose.startOver, 5),
      (CardPurpose.giveServer, 9),
      (CardPurpose.deleteServer, 10),
      (CardPurpose.pickStandIn, 11),
      (CardPurpose.acceptStandIn, 12),
      (CardPurpose.stepIn, 13),
      (CardPurpose.takeBack, 14),
    ]) {
      final order = CardOrder(server, challenge(), purpose);
      expect(order.message(Uint8List(1))[27], number);
    }
  });

  test('refuses what is meant for another server', () {
    for (final other in [
      'other.example.org',
      'example.org',
      'voice.example.org.',
      'VOICE.example.org',
      '',
    ]) {
      expect(
        () => CardOrder(server, challenge(host: other), CardPurpose.signIn),
        refuses('another address'),
        reason: other,
      );
    }
    // The port is no part of the name.
    final withPort = ServerAddress.parse('voice.example.org:8443');
    CardOrder(withPort, challenge(), CardPurpose.signIn);
  });

  test('refuses a server without a protected name', () {
    for (final address in ['http://localhost:8080', '192.0.2.1', '[::1]']) {
      final server = ServerAddress.parse(address);
      expect(server.cardName, isNull);
      expect(
        () => CardOrder(server, challenge(host: address), CardPurpose.add),
        refuses('protected'),
      );
    }
  });

  test('refuses a challenge that it does not understand', () {
    for (final wrong in [
      challenge(length: 31),
      challenge(length: 33),
      challenge(account: '1'),
      challenge(account: 'g0000000-0000-0000-0000-000000000001'),
    ]) {
      expect(
        () => CardOrder(server, wrong, CardPurpose.signIn),
        refuses('Update Null9'),
      );
    }
  });

  group('chooses', () {
    final (p256, _) = example('p256');
    final (rsa, _) = example('rsa');
    final (small, _) = example('small');
    CardOrder order(CardPurpose purpose, [List<CardCertificate>? known]) =>
        CardOrder(
          server,
          challenge(keys: {for (final one in known ?? []) hashOf(one): 'id'}),
          purpose,
        );

    test('the certificate that the account has', () {
      final signIn = order(CardPurpose.signIn, [rsa]);
      expect(signIn.choose([p256, rsa], null), rsa);
      expect(signIn.idOf(rsa.publicKey), 'id');
      expect(
        () => signIn.choose([p256], null),
        problem(CardProblem.unknownCard),
      );
    });

    test('a new one, or lets the person choose', () {
      final add = order(CardPurpose.add);
      expect(add.choose([p256, small], null), p256);
      expect(add.choose([p256, rsa], rsa.publicKey), rsa);
      expect(
        () => add.choose([p256, rsa], null),
        throwsA(
          isA<CardException>()
              .having((e) => e.problem, 'problem', CardProblem.choose)
              .having((e) => e.choices, 'choices', [p256, rsa]),
        ),
      );
      expect(() => add.choose([], null), problem(CardProblem.nothingOnIt));
      expect(() => add.choose([small], null), problem(CardProblem.unfit));
      expect(
        () => add.choose([p256], rsa.publicKey),
        problem(CardProblem.unknownCard),
      );
      expect(
        () => order(CardPurpose.add, [p256]).choose([p256], null),
        problem(CardProblem.alreadyAdded),
      );
    });
  });
}
