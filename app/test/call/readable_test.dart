import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/readable.dart';

void main() {
  late Readable readable;
  setUp(() => readable = Readable());

  bool sound(int packets, int played, {bool isMuted = false, int? asked}) {
    readable.update('t', [
      StatsReport('c', 'codec', 0, {'mimeType': 'audio/opus'}),
      StatsReport('i', 'inbound-rtp', 0, {
        'packetsReceived': packets,
        'jitterBufferEmittedCount': played,
        'totalSamplesReceived': ?asked,
      }),
    ], isMuted: isMuted);
    return readable.isReadable('t');
  }

  test('sound that arrives and is decoded is readable', () {
    expect(sound(100, 96000), isTrue);
    expect(sound(200, 192000), isTrue);
  });

  test('sound that arrives and is never decoded is not', () {
    sound(100, 96000);
    expect(sound(200, 96000), isFalse);
  });

  test('is readable again once sound is decoded', () {
    sound(100, 96000);
    sound(200, 96000);
    expect(sound(300, 97000), isTrue);
  });

  test('says nothing new while nothing arrives', () {
    sound(100, 96000);
    expect(sound(100, 96000), isTrue);
    sound(200, 96000);
    expect(sound(200, 96000), isFalse);
  });

  test('a packet still on its way to the decoder does not count', () {
    sound(100, 96000);
    expect(sound(102, 96000), isTrue);
  });

  test("the server's silence for a muted person does not count", () {
    sound(100, 96000);
    expect(sound(150, 96000, isMuted: true), isTrue);
    expect(sound(150, 96000), isTrue);
  });

  group('while nothing is played, as when the speaker stalls,', () {
    test('readable sound stays readable', () {
      sound(100, 96000, asked: 96000);
      expect(sound(200, 96000, asked: 96000), isTrue);
      // It stopped just after the last look.
      expect(sound(300, 96000, asked: 96480), isTrue);
    });

    test('unreadable sound stays unreadable', () {
      sound(100, 96000, asked: 96000);
      expect(sound(200, 96000, asked: 192000), isFalse);
      expect(sound(300, 96000, asked: 192000), isFalse);
      expect(sound(400, 97000, asked: 288000), isTrue);
    });

    test('what arrives does not count later', () {
      sound(100, 96000, asked: 96000);
      sound(200, 96000, asked: 96000);
      expect(sound(202, 96000, asked: 192000), isTrue);
      expect(sound(300, 96000, asked: 288000), isFalse);
    });
  });

  test('pictures count by the frames decoded', () {
    void picture(int packets, int frames) => readable.update('t', [
      StatsReport('i', 'inbound-rtp', 0, {
        'packetsReceived': packets,
        'framesDecoded': frames,
        'jitterBufferEmittedCount': 5,
      }),
    ], isMuted: false);
    picture(100, 30);
    picture(200, 60);
    expect(readable.isReadable('t'), isTrue);
    picture(300, 60);
    expect(readable.isReadable('t'), isFalse);
  });

  test('counts how long nothing can be read', () {
    sound(100, 96000);
    for (var i = 1; i <= 3; i++) {
      sound(100 + i * 100, 96000);
      expect(readable.timesStalled('t'), i);
    }
    // Nothing came, which says nothing.
    sound(400, 96000);
    expect(readable.timesStalled('t'), 3);
    sound(500, 97000);
    expect(readable.timesStalled('t'), 0);
  });

  test('a stream that starts again counts from its new start', () {
    sound(1000, 96000);
    expect(sound(10, 0), isTrue);
    expect(sound(60, 0), isFalse);
  });

  test('a track that is gone is forgotten', () {
    sound(100, 96000);
    sound(200, 96000);
    readable.remove('t');
    expect(readable.isReadable('t'), isTrue);
  });

  group('pictures that never start', () {
    late NeverStarted neverStarted;
    setUp(() => neverStarted = NeverStarted());

    bool pictures(int packets, [int decoded = 0]) => neverStarted.update('t', [
      StatsReport('i', 'inbound-rtp', 0, {
        'packetsReceived': packets,
        'framesDecoded': decoded,
      }),
    ]);

    test('are noticed once, after a few checks', () {
      expect(
        [for (var i = 1; i <= 6; i++) pictures(i * 50)],
        [false, false, false, true, false, false],
      );
    });

    test('are not noticed while nothing arrives', () {
      expect([for (var i = 0; i < 6; i++) pictures(50)], everyElement(isFalse));
    });

    test('are not noticed once a picture is decoded', () {
      expect([
        for (var i = 1; i <= 6; i++) pictures(i * 50, i),
      ], everyElement(isFalse));
    });
  });
}
