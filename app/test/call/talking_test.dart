import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/talking.dart';

void main() {
  late Talking talking;
  var heard = 0;
  var concealed = 0;
  setUp(() {
    talking = Talking();
    heard = 48000;
    concealed = 0;
  });

  /// One look, 150 ms of sound after the last. [decoded] is how much of it was really
  /// decoded. The library makes up the rest.
  bool look({double decoded = 1, double level = 0.2, double volume = 1}) {
    heard += 7200;
    concealed += (7200 * (1 - decoded)).round();
    talking.hear([
      StatsReport('c', 'codec', 0, {'mimeType': 'audio/opus'}),
      StatsReport('i', 'inbound-rtp', 0, {
        'kind': 'audio',
        'trackIdentifier': 't',
        'totalSamplesReceived': heard,
        'concealedSamples': concealed,
        'audioLevel': level,
      }),
    ], volumeOf: (_) => volume);
    return talking.isTalking('t');
  }

  test('decoded sound that is loud enough is talking', () {
    expect(look(), isFalse, reason: 'nothing to compare with yet');
    expect(look(), isTrue);
    expect(talking.isTalking('another'), isFalse);
  });

  test('sound that was not decoded is never talking, however loud', () {
    look();
    expect(look(decoded: 0, level: 1), isFalse);
    expect(look(decoded: 0.2, level: 1), isFalse);
  });

  test('a word that starts in the middle of a look counts at once', () {
    look(decoded: 0);
    expect(look(decoded: 0.5), isTrue);
  });

  test('quiet noise is not talking', () {
    look();
    expect(look(level: 0.003), isFalse);
  });

  test('a lower volume changes nothing', () {
    look(volume: 0.1);
    expect(look(level: 0.004, volume: 0.1), isTrue);
    expect(look(level: 0.0003, volume: 0.1), isTrue, reason: 'a short pause');
  });

  test('without any volume, only decoding counts', () {
    look(volume: 0, level: 0);
    expect(look(volume: 0, level: 0), isTrue);
    for (var i = 0; i < 3; i++) {
      look(volume: 0, level: 0, decoded: 0);
    }
    expect(talking.isTalking('t'), isFalse);
  });

  test('short pauses between words do not flicker', () {
    look();
    look();
    expect(look(level: 0), isTrue);
    expect(look(level: 0), isTrue);
    expect(look(level: 0), isFalse);
  });

  test('starts again when the connection was rebuilt', () {
    look();
    look();
    heard = concealed = 0;
    expect(look(), isTrue, reason: 'still a short pause');
    look();
    expect(look(decoded: 0), isFalse);
    expect(look(), isTrue);
  });

  test('the click at the start of a closed microphone is not talking', () {
    heard = 0;
    // The library lets the level fade to a quarter every 100 ms.
    for (final level in [0.7, 0.044, 0.011]) {
      expect(look(level: level), isFalse);
    }
    expect(look(), isTrue, reason: 'now they really talk');
  });

  test('says whether anything changed', () {
    List<StatsReport> mine(double level) => [
      StatsReport('s', 'media-source', 0, {
        'kind': 'audio',
        'trackIdentifier': 'mine',
        'audioLevel': level,
      }),
      StatsReport('v', 'media-source', 0, {
        'kind': 'video',
        'trackIdentifier': 'share',
      }),
    ];
    bool hear(double level) => talking.hear(mine(level), volumeOf: (_) => 1);
    expect(hear(0.2), isTrue);
    expect(talking.isTalking('mine'), isTrue);
    expect(hear(0.2), isFalse);
    expect([hear(0), hear(0), hear(0)], [false, false, true]);
    expect(talking.isTalking('mine'), isFalse);
  });

  group('silent', () {
    bool hears(String type, Map<String, Object> values) => talking.hear([
      StatsReport('x', type, 0, {
        'kind': 'audio',
        'trackIdentifier': 't',
        ...values,
      }),
    ], volumeOf: (_) => 1);

    test('is someone from whom nothing has arrived', () {
      expect(talking.isSilent('t'), isFalse, reason: 'not known yet');
      expect(hears('inbound-rtp', {'packetsReceived': 0}), isTrue);
      expect(talking.isSilent('t'), isTrue);
      expect(hears('inbound-rtp', {'packetsReceived': 1}), isTrue);
      expect(talking.isSilent('t'), isFalse);
    });

    test('is someone from whom nothing arrives for 2 seconds', () {
      hears('inbound-rtp', {'packetsReceived': 6});
      for (var i = 0; i < 13; i++) {
        expect(hears('inbound-rtp', {'packetsReceived': 6}), isFalse);
      }
      expect(talking.isSilent('t'), isFalse);
      expect(hears('inbound-rtp', {'packetsReceived': 6}), isTrue);
      expect(talking.isSilent('t'), isTrue);
      expect(hears('inbound-rtp', {'packetsReceived': 7}), isTrue);
      expect(talking.isSilent('t'), isFalse);
    });

    test('is a received track that the library does not report yet', () {
      bool look() =>
          talking.hear(const [], volumeOf: (_) => 1, received: ['t', null]);
      expect(look(), isTrue);
      expect(talking.isSilent('t'), isTrue);
      expect(look(), isFalse);
      expect(hears('inbound-rtp', {'packetsReceived': 1}), isTrue);
      expect(talking.isSilent('t'), isFalse);
    });

    test('is a microphone that gives no sound for 2 seconds', () {
      bool mine(double seconds) =>
          hears('media-source', {'totalSamplesDuration': seconds});
      mine(1);
      expect(talking.isSilent('t'), isFalse);
      for (var i = 0; i < 13; i++) {
        mine(1);
      }
      expect(talking.isSilent('t'), isFalse);
      expect(mine(1), isTrue);
      expect(talking.isSilent('t'), isTrue);
      expect(mine(1), isFalse);
      expect(mine(1.1), isTrue);
      expect(talking.isSilent('t'), isFalse);
    });
  });

  test('what a closed microphone hears never counts, also not later', () {
    var seconds = 0.0;
    bool listen({required bool isClosed, double level = 0.2}) {
      seconds += 0.15;
      talking.hear(
        [
          StatsReport('m', 'media-source', 0, {
            'kind': 'audio',
            'trackIdentifier': 'mine',
            'audioLevel': level,
            'totalSamplesDuration': seconds,
          }),
        ],
        volumeOf: (_) => 1,
        closed: [if (isClosed) 'mine'],
      );
      return talking.isTalking('mine');
    }

    expect(listen(isClosed: false), isTrue);
    // At once, without the wait for a pause between words.
    expect(listen(isClosed: true), isFalse);
    expect(listen(isClosed: true), isFalse);
    expect(listen(isClosed: false, level: 0), isFalse);
    expect(listen(isClosed: false), isTrue);
  });

  test('forgets tracks that are gone', () {
    look();
    look();
    talking.hear(const [], volumeOf: (_) => 1);
    expect(talking.isTalking('t'), isFalse);
  });
}
