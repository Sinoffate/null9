import 'dart:async';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/security_keys/android_keys.dart';
import 'package:null9/security_keys/key_order.dart';
import 'package:null9/security_keys/key_reader.dart';
import 'package:null9/security_keys/linux_keys.dart';
import 'package:null9/security_keys/windows_keys.dart';

Matcher _fails(KeyProblem problem, {int? triesLeft}) => throwsA(
  isA<KeyException>()
      .having((e) => e.problem, 'problem', problem)
      .having((e) => e.triesLeft, 'triesLeft', triesLeft),
);

void main() {
  final order = KeyOrder.toSign(ServerAddress.parse('voice.example.org'), {
    'rpId': 'voice.example.org',
    'challenge': 'AAECAwQFBgcICQoLDA0ODw',
    'allowCredentials': [
      {'type': 'public-key', 'id': 'AQID'},
    ],
  });

  group('Android', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('null9/security_keys');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('passes on the server, and reads the answer', () async {
      late MethodCall asked;
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked = call;
        return {
          'id': Uint8List.fromList([1]),
          'data': Uint8List.fromList([2]),
          'signature': Uint8List.fromList([3]),
          'user': null,
        };
      });
      final answer = await AndroidKeys().ask(order, pin: '1234');
      expect(asked.method, 'sign');
      final sent = asked.arguments as Map;
      expect((sent['rpId'], sent['pin']), ('voice.example.org', '1234'));
      expect(sent['clientData'], order.clientData);
      expect(answer.toJson(order)['id'], 'AQ');
    });

    test('says what went wrong', () async {
      for (final (code, left, problem) in [
        ('pinWrong', 3, KeyProblem.pinWrong),
        ('tooLate', null, KeyProblem.tooLate),
        ('something new', null, KeyProblem.failed),
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => throw PlatformException(code: code, details: left),
        );
        await expectLater(
          AndroidKeys().ask(order),
          _fails(problem, triesLeft: left),
        );
      }
    });
  });

  group('Linux', () {
    test('writes an attestation without the model of the key', () {
      final data = List.generate(60, (i) => i + 1);
      final written = attestationFrom(
        Uint8List.fromList([0x58, data.length, ...data]),
      );
      expect(written, [
        0xa3,
        ...[0x63, ...'fmt'.codeUnits, 0x64, ...'none'.codeUnits],
        ...[0x67, ...'attStmt'.codeUnits, 0xa0],
        ...[0x68, ...'authData'.codeUnits, 0x58, 60],
        ...data.sublist(0, 37),
        ...List.filled(16, 0),
        ...data.sublist(53),
      ]);
    });

    test('reads bytes of any length, and nothing else', () {
      for (final (length, head) in [
        (0, [0x40]),
        (23, [0x57]),
        (24, [0x58, 24]),
        (255, [0x58, 255]),
        (700, [0x59, 2, 188]),
      ]) {
        final bytes = List.filled(length, 7);
        expect(bytesInCbor(Uint8List.fromList([...head, ...bytes])), bytes);
        final tooLong = Uint8List.fromList([...head, ...bytes, 7]);
        expect(() => bytesInCbor(tooLong), _fails(KeyProblem.failed));
      }
      for (final wrong in [
        <int>[],
        [0x58],
        [0x60],
        [0x59, 1],
      ]) {
        expect(
          () => bytesInCbor(Uint8List.fromList(wrong)),
          _fails(KeyProblem.failed),
        );
      }
    });

    test('explains the numbers of libfido2', () {
      expect(linuxProblem(0x19), KeyProblem.alreadyAdded);
      expect(linuxProblem(0x2e), KeyProblem.unknownKey);
      expect(linuxProblem(0x36), KeyProblem.pinNeeded);
      expect(linuxProblem(-9), KeyProblem.failed);
    });
  });

  // With the system's own code. No key has to be there.
  test('stops waiting for a key when it is told to', () async {
    final keys = KeyReader.find();
    if (keys == null) {
      markTestSkipped('This system has nothing for security keys');
      return;
    }
    // Twice, because the first must leave nothing behind.
    for (var i = 0; i < 2; i++) {
      final ended = expectLater(keys.ask(order), _fails(KeyProblem.cancelled));
      // Windows forgets it if it has not started waiting yet.
      final again = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => keys.cancel(),
      );
      await ended;
      again.cancel();
    }
  });

  group('Windows', () {
    // As a 64-bit compiler lays out Microsoft's webauthn.h.
    test('has the right sizes', () {
      expect(sizeOf<RpEntity>(), 32);
      expect(sizeOf<UserEntity>(), 40);
      expect(sizeOf<CoseParameter>(), 24);
      expect(sizeOf<Counted>(), 16);
      expect(sizeOf<ClientData>(), 24);
      expect(sizeOf<Credential>(), 24);
      expect(sizeOf<MakeOptions>(), 80);
      expect(sizeOf<SignOptions>(), 80);
    });

    test('explains the numbers of Windows', () {
      KeyProblem problem(int number, {bool isNew = false}) =>
          windowsProblem(number.toSigned(32), isNew: isNew);
      expect(problem(0x8009000f, isNew: true), KeyProblem.alreadyAdded);
      expect(problem(0x800704c7), KeyProblem.cancelled);
      expect(problem(0x80070057), KeyProblem.failed);
    });
  });
}
