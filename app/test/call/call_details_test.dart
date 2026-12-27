import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/call_details.dart';

StatsReport _report(String id, String type, Map<String, Object?> values) =>
    StatsReport(id, type, 0, values);

/// What the library says after so many seconds in which two others talked. The first one
/// has lost [lost] packets so far, and the server missed [missed] of ours. In each
/// direction, [again] were sent twice.
List<StatsReport> _after(
  int second, {
  int lost = 0,
  int missed = 0,
  int again = 0,
  bool isMuted = false,
  bool hasAnswer = true,
  double ping = 0.024,
}) => [
  // One that was tried before, and does not count.
  _report('old', 'candidate-pair', {'currentRoundTripTime': 9}),
  _report('up', 'candidate-pair', {'currentRoundTripTime': ping}),
  _report('down', 'candidate-pair', {'currentRoundTripTime': 0.02}),
  _report('t1', 'transport', {'selectedCandidatePairId': 'up'}),
  _report('t2', 'transport', {'selectedCandidatePairId': 'down'}),
  _report('c', 'codec', {'mimeType': 'audio/opus'}),
  for (final (id, jitter, lost) in [('ben', 0.003, lost), ('cy', 0.007, 0)])
    _report(id, 'inbound-rtp', {
      'kind': 'audio',
      'codecId': 'c',
      'packetsReceived': 1000 + 50 * second - lost,
      'packetsLost': lost,
      'nackCount': id == 'ben' ? again : 0,
      'jitter': jitter,
      'bytesReceived': 7000 * second,
      'headerBytesReceived': 1000 * second,
      'jitterBufferDelay': 0.05 * 48000 * second,
      'jitterBufferEmittedCount': 48000 * second,
    }),
  _report('screen', 'inbound-rtp', {
    'kind': 'video',
    'packetsReceived': 9000 * second,
    'packetsLost': 900 * second,
  }),
  _report('me', 'outbound-rtp', {
    'kind': 'audio',
    'ssrc': 5,
    'codecId': 'c',
    'packetsSent': isMuted ? 0 : 50 * second + again,
    'retransmittedPacketsSent': again,
    'bytesSent': isMuted ? 0 : 7000 * second,
    'headerBytesSent': isMuted ? 0 : 1000 * second,
  }),
  if (hasAnswer)
    _report('answer', 'remote-inbound-rtp', {
      'kind': 'audio',
      'ssrc': 5,
      'packetsLost': missed,
      'jitter': 0.002,
    }),
];

CallDetails _measure(
  int seconds,
  List<StatsReport> Function(int second) reports,
) {
  final meter = CallMeter();
  late CallDetails details;
  for (var second = 0; second <= seconds; second++) {
    details = meter.read(reports(second), Duration(seconds: second));
  }
  return details;
}

void main() {
  test('the voices of a call are measured together', () {
    final details = _measure(4, _after);
    expect(details.ping, const Duration(milliseconds: 24));
    expect(details.received.lost, 0);
    expect(details.received.jitter, const Duration(milliseconds: 7));
    expect(details.received.kbps, 128);
    expect(details.sent.lost, 0);
    expect(details.sent.jitter, const Duration(milliseconds: 2));
    expect(details.sent.kbps, 64);
    expect(details.held, const Duration(milliseconds: 50));
    expect(details.codec, 'opus');
    expect(details.problem, isNull);
  });

  test('losses are noticed in each direction, and forgotten later', () {
    final received = _measure(5, (second) => _after(second, lost: 4 * second));
    expect(received.received.lost, closeTo(0.04, 0.001));
    expect(received.problem, CallProblem.lossReceived);

    final sent = _measure(5, (second) => _after(second, missed: 2 * second));
    expect(sent.sent.lost, closeTo(0.04, 0.001));
    expect(sent.problem, CallProblem.lossSent);

    final later = _measure(
      14,
      (second) => _after(second, lost: second < 3 ? 0 : 40),
    );
    expect(later.received.lost, 0);
    expect(later.problem, isNull);
  });

  test('what was sent again in time counts as lost on the way', () {
    final details = _measure(5, (second) => _after(second, again: 4 * second));
    expect(details.received.lost, closeTo(0.04, 0.001));
    expect(details.sent.lost, closeTo(0.08, 0.001));
  });

  test('the sound of a shared screen is not a voice', () {
    List<StatsReport> withShares(int second) => [
      ..._after(second),
      _report('film', 'inbound-rtp', {
        'kind': 'audio',
        'trackIdentifier': 'theirs',
        'packetsReceived': 50 * second,
        'packetsLost': 50 * second,
        'bytesReceived': 90000 * second,
      }),
      _report('source', 'media-source', {'trackIdentifier': 'mine'}),
      _report('game', 'outbound-rtp', {
        'kind': 'audio',
        'mediaSourceId': 'source',
        'packetsSent': 50 * second,
        'bytesSent': 90000 * second,
      }),
    ];
    final meter = CallMeter();
    late CallDetails details;
    for (var second = 0; second < 5; second++) {
      details = meter.read(
        withShares(second),
        Duration(seconds: second),
        notVoice: {'mine', 'theirs'},
      );
    }
    expect((details.received.kbps, details.received.lost), (128, 0));
    expect(details.sent.kbps, 64);
  });

  test('something that only came late is not lost', () {
    final details = _measure(3, (second) => _after(second, lost: 9 - second));
    expect(details.received.lost, 0);
  });

  test('a long way to the server and uneven sound are noticed', () {
    expect(
      _measure(2, (second) => _after(second, ping: 0.3)).problem,
      CallProblem.ping,
    );
    expect(
      const CallDetails(received: VoiceWay(jitter: Duration(milliseconds: 60)))
          .problem,
      CallProblem.jitter,
    );
  });

  test('without sound there is nothing to say about it', () {
    final first = _measure(0, _after);
    expect(first.ping, isNotNull);
    expect(first.received.lost, isNull);

    final muted = _measure(5, (second) => _after(second, isMuted: true));
    expect((muted.sent.kbps, muted.sent.lost), (null, null));
    expect(muted.received.lost, 0);

    final early = _measure(3, (second) => _after(second, hasAnswer: false));
    expect(early.sent.kbps, 64);
    expect((early.sent.lost, early.sent.jitter), (null, null));
  });

  test('someone who joins or starts again does not look like a loss', () {
    final meter = CallMeter()
      ..read(const [], Duration.zero)
      ..read(_after(50, lost: 500), const Duration(seconds: 1));
    final details = meter.read(_after(2), const Duration(seconds: 2));
    expect(details.received.lost, isNull);
    expect(meter.read(_after(4), const Duration(seconds: 4)).received.lost, 0);
  });
}
