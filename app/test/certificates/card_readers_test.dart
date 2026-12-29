import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/certificates/android_cards.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/certificate.dart';
import 'package:null9/certificates/linux_cards.dart';
import 'package:null9/certificates/windows_cards.dart';

import 'card_order_test.dart' show challenge, hashOf, problem;
import 'examples.dart';

final _server = ServerAddress.parse('voice.example.org');

CardOrder _order(CardPurpose purpose, [List<CardCertificate>? known]) =>
    CardOrder(
      _server,
      challenge(keys: {for (final one in known ?? []) hashOf(one): 'id'}),
      purpose,
    );

/// As OpenSSL takes an ECDSA signature.
List<int> derFrom(Uint8List signature) {
  List<int> number(Uint8List bytes) {
    final start = bytes.indexWhere((byte) => byte != 0);
    final short = [if (bytes[start] >= 0x80) 0, ...bytes.skip(start)];
    return [0x02, short.length, ...short];
  }

  final half = signature.length ~/ 2;
  final both = [
    ...number(Uint8List.sublistView(signature, 0, half)),
    ...number(Uint8List.sublistView(signature, half)),
  ];
  return [0x30, both.length, ...both];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android', () {
    const channel = MethodChannel('null9/smart_cards');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    /// What the app answers to what is on the card.
    Future<Object?> choose(List<Uint8List> found) {
      final answer = Completer<Object?>();
      const codec = StandardMethodCodec();
      messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall('choose', found)),
        (reply) => answer.complete(codec.decodeEnvelope(reply!)),
      );
      return answer.future;
    }

    test('asks for the PIN before the first tap', () async {
      await expectLater(
        AndroidCards().ask(_order(CardPurpose.add)),
        problem(CardProblem.pinNeeded),
      );
    });

    test('tells the card what to sign, and reads the answer', () async {
      final (certificate, publicKey) = example('p256');
      final der = exampleDer('p256');
      final order = _order(CardPurpose.signIn, [certificate]);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect((call.arguments as Map)['pin'], '123456');
        final chosen = await choose([Uint8List(3), der]) as Map;
        expect(chosen['index'], 1);
        expect(chosen['kind'], 'p256');
        expect(chosen['message'], order.message(publicKey));
        return {
          'certificate': der,
          'signature': Uint8List.fromList([0x30, 6, 2, 1, 7, 2, 1, 8]),
        };
      });
      final answer = await AndroidCards().ask(order, pin: '123456');
      expect(answer.publicKey, publicKey);
      expect(answer.signature, hasLength(64));
      expect((answer.signature[31], answer.signature[63]), (7, 8));
    });

    test('says what went wrong', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(await choose([exampleDer('p256')]), isNull);
        throw PlatformException(code: 'cancelled');
      });
      await expectLater(
        AndroidCards().ask(_order(CardPurpose.signIn), pin: '1'),
        problem(CardProblem.unknownCard),
      );
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'pinWrong', details: 2),
      );
      await expectLater(
        AndroidCards().ask(_order(CardPurpose.signIn), pin: '1'),
        throwsA(
          isA<CardException>()
              .having((e) => e.problem, 'problem', CardProblem.pinWrong)
              .having((e) => e.triesLeft, 'triesLeft', 2),
        ),
      );
    });
  });

  group('Linux', () {
    const library = '/usr/lib/softhsm/libsofthsm2.so';
    final canRun =
        Platform.isLinux &&
        File(library).existsSync() &&
        File('/usr/bin/pkcs11-tool').existsSync();
    late Directory folder;

    Future<void> run(String program, List<String> options) async {
      final done = await Process.run(program, options);
      if (done.exitCode != 0) fail('$program: ${done.stderr}');
    }

    // SoftHSM is a card in software. It gets a certificate for each kind of key.
    setUpAll(() async {
      if (!canRun) return;
      folder = Directory.systemTemp.createTempSync('null9-cards');
      final path = folder.path;
      Directory('$path/tokens').createSync();
      File('$path/conf')
          .writeAsStringSync('directories.tokendir = $path/tokens');
      // The library reads it from the environment of this process.
      using((arena) {
        DynamicLibrary.process().lookupFunction<
          Int Function(Pointer<Utf8>, Pointer<Utf8>, Int),
          int Function(Pointer<Utf8>, Pointer<Utf8>, int)
        >('setenv')(
          'SOFTHSM2_CONF'.toNativeUtf8(allocator: arena),
          '$path/conf'.toNativeUtf8(allocator: arena),
          1,
        );
      });
      final tool = [
        ...['env', 'SOFTHSM2_CONF=$path/conf', 'pkcs11-tool'],
        ...['--module', library],
      ];
      await run(tool.first, [
        ...tool.skip(1),
        ...['--init-token', '--slot-index', '0', '--label', 'card'],
        ...['--so-pin', '12345678'],
      ]);
      await run(tool.first, [
        ...tool.skip(1),
        ...['--token-label', 'card', '--init-pin', '--login'],
        ...['--so-pin', '12345678', '--pin', '123456'],
      ]);
      for (final (i, (name, options)) in [
        ('p256', ['EC', '-pkeyopt', 'ec_paramgen_curve:P-256']),
        ('p384', ['EC', '-pkeyopt', 'ec_paramgen_curve:P-384']),
        ('rsa', ['RSA', '-pkeyopt', 'rsa_keygen_bits:2048']),
      ].indexed) {
        final key = '$path/$name.key';
        await run('openssl', [
          'genpkey',
          '-algorithm',
          ...options,
          '-out',
          key,
        ]);
        await run('openssl', [
          ...['req', '-x509', '-key', key, '-subj', '/CN=$name'],
          ...['-outform', 'DER', '-out', '$path/$name.der'],
        ]);
        await run('openssl', [
          ...['pkey', '-in', key, '-pubout', '-out', '$path/$name.pub'],
        ]);
        await run('openssl', [
          ...['pkey', '-in', key, '-outform', 'DER', '-out', '$key.der'],
        ]);
        for (final (kind, file) in [
          ('privkey', '$key.der'),
          ('cert', '$path/$name.der'),
        ]) {
          await run(tool.first, [
            ...tool.skip(1),
            ...['--token-label', 'card', '--login', '--pin', '123456'],
            ...['--write-object', file, '--type', kind, '--id', '0$i'],
            if (kind == 'privkey') '--usage-sign',
          ]);
        }
      }
    });
    tearDownAll(() {
      if (canRun) folder.deleteSync(recursive: true);
    });

    CardCertificate made(String name) => CardCertificate.read(
      File('${folder.path}/$name.der').readAsBytesSync(),
    );

    test('signs with each kind of key, as OpenSSL checks', () async {
      final cards = LinuxCards.pretend(library);
      for (final name in ['p256', 'p384', 'rsa']) {
        final one = made(name);
        final order = _order(CardPurpose.signIn, [one]);
        final answer = await cards.ask(order, pin: '123456');
        expect(answer.publicKey, one.publicKey);
        final path = folder.path;
        File('$path/message').writeAsBytesSync(order.message(one.publicKey));
        File('$path/signature').writeAsBytesSync(
          name == 'rsa' ? answer.signature : derFrom(answer.signature),
        );
        await run('openssl', [
          ...['dgst', name == 'p384' ? '-sha384' : '-sha256'],
          ...['-verify', '$path/$name.pub', '-signature', '$path/signature'],
          if (name == 'rsa') ...[
            ...['-sigopt', 'rsa_padding_mode:pss'],
            ...[
              '-sigopt',
              'rsa_pss_saltlen:32',
              '-sigopt',
              'rsa_mgf1_md:sha256',
            ],
          ],
          '$path/message',
        ]);
      }
    }, skip: !canRun);

    test('lets the person choose, and asks for the PIN', () async {
      final cards = LinuxCards.pretend(library);
      final add = _order(CardPurpose.add);
      await expectLater(cards.ask(add), problem(CardProblem.choose));
      final chosen = made('p384').publicKey;
      await expectLater(
        cards.ask(add, chosen: chosen),
        problem(CardProblem.pinNeeded),
      );
      await expectLater(
        cards.ask(add, chosen: chosen, pin: '654321'),
        problem(CardProblem.pinWrong),
      );
      final answer = await cards.ask(add, chosen: chosen, pin: '123456');
      expect(answer.publicKey, chosen);
      expect(answer.signature, hasLength(96));
      await expectLater(
        cards.ask(_order(CardPurpose.signIn), pin: '123456'),
        problem(CardProblem.unknownCard),
      );
    }, skip: !canRun);

    test('stops waiting for a card when it is told to', () async {
      final cards = LinuxCards.find();
      if (cards == null) {
        markTestSkipped('This system has nothing for smart cards');
        return;
      }
      for (var i = 0; i < 2; i++) {
        final ended = expectLater(
          cards.ask(_order(CardPurpose.signIn)),
          problem(CardProblem.cancelled),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        cards.cancel();
        await ended;
      }
    }, skip: !Platform.isLinux);

    test('explains the numbers of PKCS #11', () {
      expect(linuxCardProblem(0xa0), CardProblem.pinWrong);
      expect(linuxCardProblem(0xa4), CardProblem.pinBlocked);
      expect(linuxCardProblem(0x70), CardProblem.unfit);
      expect(linuxCardProblem(5), CardProblem.failed);
    });

    test('has the right sizes', () {
      // As a 64-bit compiler lays out pkcs11.h.
      expect(sizeOf<CardAttribute>(), 24);
      expect(sizeOf<CardMechanism>(), 24);
      expect(sizeOf<PssParameters>(), 24);
    }, skip: Platform.isWindows);
  });

  group('Windows', () {
    test('has the right sizes', () {
      expect(sizeOf<CertificateContext>(), 40);
      expect(sizeOf<PssPadding>(), 16);
    });

    test('looks through the certificates of this person', () async {
      // A computer in the cloud has none on a card.
      await expectLater(
        WindowsCards().ask(_order(CardPurpose.signIn)),
        problem(CardProblem.noCard),
      );
    }, skip: !Platform.isWindows);

    test('explains the numbers of Windows', () {
      CardProblem of(int number) => windowsCardProblem(number.toSigned(32));
      expect(of(0x8010006e), CardProblem.cancelled);
      expect(of(0x8010006c), CardProblem.pinBlocked);
      expect(of(0x80070057), CardProblem.failed);
    });
  });
}
