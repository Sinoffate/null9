import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/setup_check/livekit_test_call.dart';
import 'package:null9/setup_check/own_address.dart';
import 'package:null9/setup_check/test_call.dart';
import 'package:null9/setup_check/upload_meter.dart';

const _udp =
    'candidate:1 1 udp 2130706431 203.0.113.5 7882 typ host generation 0';
const _tcp =
    'candidate:2 1 TCP 1671430143 203.0.113.5 7881 typ host tcptype passive';

class _Watch extends Stopwatch {
  Duration at = Duration.zero;

  @override
  Duration get elapsed => at;
}

void main() {
  test('an address counts for one way only', () {
    expect(isOfWay(_udp, CallWay.udp), isTrue);
    expect(isOfWay(_udp, CallWay.tcp), isFalse);
    expect(isOfWay(_tcp, CallWay.tcp), isTrue);
    expect(isOfWay(_tcp, CallWay.udp), isFalse);
    // The end of the list.
    for (final way in CallWay.values) {
      expect(isOfWay('', way), isTrue);
    }
    const sdp = 'v=0\r\na=$_udp\r\na=$_tcp\r\na=mid:0\r\n';
    expect(onlyWay(sdp, CallWay.udp), 'v=0\r\na=$_udp\r\na=mid:0\r\n');
    expect(onlyWay(sdp, CallWay.tcp), 'v=0\r\na=$_tcp\r\na=mid:0\r\n');
  });

  group('asking for the own address', () {
    late RawDatagramSocket server;
    late int questions;
    Uint8List? Function(Uint8List question) answer = (_) => null;
    setUp(() async {
      questions = 0;
      server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((_) {
        final asked = server.receive();
        if (asked == null) return;
        questions++;
        expect(asked.data, hasLength(20));
        if (answer(asked.data) case final text?) {
          server.send(text, asked.address, asked.port);
        }
      });
    });
    tearDown(() => server.close());

    Uint8List good(Uint8List question) => Uint8List.fromList(question)..[0] = 1;

    Future<bool> ask({Future<void>? stopped}) => findsOwnAddress(
      '127.0.0.1',
      port: server.port,
      patience: const Duration(milliseconds: 1300),
      stopped: stopped ?? Future.delayed(const Duration(seconds: 9)),
    );

    test('takes only the answer to its own question', () async {
      answer = (question) => good(question)..[1] = 1;
      expect(await ask(), isTrue);
      // Any program can send something back.
      answer = (question) => good(question)
        ..[1] = 1
        ..[19] ^= 1;
      expect(await ask(), isFalse);
      answer = (question) => question;
      expect(await ask(), isFalse);
      answer = (_) => Uint8List(3);
      expect(await ask(), isFalse);
    });

    test('asks again when a packet got lost', () async {
      answer = (question) => questions < 2 ? null : (good(question)..[1] = 1);
      expect(await ask(), isTrue);
      expect(questions, 2);
    });

    test('ends at once when the check stops', () async {
      answer = (_) => null;
      final watch = Stopwatch()..start();
      expect(await ask(stopped: Future.value()), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });

  group('the upload', () {
    late _Watch watch;
    late UploadMeter meter;
    setUp(() => meter = UploadMeter(watch: watch = _Watch()));
    void arrives(int ms, int bytes) {
      watch.at = Duration(milliseconds: ms);
      meter.add(bytes);
    }

    test('is the best second, once it got going', () {
      var ms = 0;
      for (; ms < 1000; ms += 100) {
        arrives(ms, 10000);
      }
      for (; ms <= 3000; ms += 100) {
        arrives(ms, 500000);
      }
      expect(meter.mbps, closeTo(40, 0.1));
    });

    test('of a fast line counts from the start', () {
      arrives(400, 5000000);
      arrives(500, 5000000);
      expect(meter.mbps, closeTo(160, 0.1));
    });

    test('says nothing when next to nothing came', () {
      arrives(100, 50000);
      expect(meter.mbps, isNull);
    });
  });
}
