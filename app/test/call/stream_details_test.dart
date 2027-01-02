import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/stream_details.dart';

StatsReport _report(String type, Map<String, Object?> values, {String? id}) =>
    StatsReport(id ?? type, type, 0, values);

List<StatsReport> _incoming(
  int second, {
  int lost = 0,
  int skipped = 0,
  String id = 'in',
}) => [
  // One that was tried before, and does not count.
  _report('candidate-pair', {'currentRoundTripTime': 9}, id: 'old'),
  _report('candidate-pair', {'currentRoundTripTime': 0.024}, id: 'used'),
  _report('transport', {'selectedCandidatePairId': 'used'}),
  _report('codec', {'mimeType': 'audio/opus'}, id: 'other'),
  _report('codec', {'mimeType': 'video/VP8'}, id: 'c'),
  _report('inbound-rtp', {
    'codecId': 'c',
    'frameWidth': 1920,
    'frameHeight': 1080,
    'framesDecoded': 100 + 30 * second,
    'framesDropped': skipped,
    'bytesReceived': 5000 + 490000 * second,
    'headerBytesReceived': 10000 * second,
    'packetsReceived': 400 * second,
    'packetsLost': lost,
    'jitterBufferDelay': 1.5 * second,
    'jitterBufferEmittedCount': 30 * second,
    'powerEfficientDecoder': false,
  }, id: id),
];

void main() {
  test('what a viewer sees comes from the last seconds', () {
    final meter = StreamMeter(isMine: false);
    final first = meter.read(_incoming(0), Duration.zero)!;
    expect((first.width, first.height, first.codec), (1920, 1080, 'VP8'));
    expect([first.frameRate, first.kbps, first.lost], everyElement(isNull));

    late StreamDetails details;
    for (var second = 1; second <= 6; second++) {
      details = meter.read(_incoming(second), Duration(seconds: second))!;
    }
    expect(details.frameRate, 30);
    expect(details.kbps, 4000);
    expect(details.roundTrip, const Duration(milliseconds: 24));
    expect(details.held, const Duration(milliseconds: 50));
    expect((details.lost, details.skipped), (0, 0));
    expect(details.usesHardware, isFalse);
    expect(details.trouble, isNull);
  });

  test('losses are noticed, and forgotten after a few seconds', () {
    final meter = StreamMeter(isMine: false)..read(_incoming(0), Duration.zero);
    final bad = meter.read(_incoming(1, lost: 40), const Duration(seconds: 1))!;
    expect(bad.lost, closeTo(40 / 440, 0.001));
    expect(bad.trouble, StreamTrouble.loss);
    StreamDetails? later;
    for (var second = 2; second <= 6; second++) {
      later = meter.read(
        // What was only late counts as lost no longer.
        _incoming(second, lost: 39),
        Duration(seconds: second),
      );
    }
    expect(later!.lost, 0);
    expect(later.trouble, isNull);
  });

  test('a device that is too slow is noticed', () {
    final meter = StreamMeter(isMine: false)..read(_incoming(0), Duration.zero);
    final details = meter.read(
      _incoming(1, skipped: 10),
      const Duration(seconds: 1),
    )!;
    expect(details.skipped, 0.25);
    expect(details.trouble, StreamTrouble.slowDevice);
  });

  test('a stream that starts again is measured anew', () {
    final meter = StreamMeter(isMine: false)
      ..read(_incoming(50), Duration.zero);
    final again = meter.read(
      _incoming(1, id: 'new'),
      const Duration(seconds: 1),
    )!;
    expect(again.kbps, isNull);
    expect(meter.read(const [], const Duration(seconds: 2)), isNull);
    expect(meter.read(_incoming(3), const Duration(seconds: 3))!.kbps, isNull);
  });

  test('the person who shares sees what keeps the picture down', () {
    List<StatsReport> sent(int second, String limit) => [
      _report('outbound-rtp', {
        'frameWidth': 1280,
        'frameHeight': 720,
        'framesSent': 15 * second,
        'bytesSent': 125000 * second,
        'qualityLimitationReason': limit,
        'powerEfficientEncoder': true,
      }),
      _report('remote-inbound-rtp', {
        'fractionLost': 0.01,
        'roundTripTime': 0.03,
      }),
    ];
    StreamDetails measured(String limit) =>
        (StreamMeter(isMine: true)..read(sent(0, limit), Duration.zero)).read(
          sent(2, limit),
          const Duration(seconds: 2),
        )!;

    final details = measured('none');
    expect((details.frameRate, details.kbps), (15, 1000));
    expect(details.lost, 0.01);
    expect(details.roundTrip, const Duration(milliseconds: 30));
    expect(details.usesHardware, isTrue);
    expect(details.trouble, isNull);
    expect(measured('cpu').trouble, StreamTrouble.slowDevice);
    expect(measured('bandwidth').trouble, StreamTrouble.slowConnection);
  });

  test('a graphics card that could send more has a slow connection', () {
    SendLimit? limit({required int kbps, required int? goal}) {
      List<StatsReport> sent(int second) => [
        _report('outbound-rtp', {
          'bytesSent': kbps * 125 * second,
          StreamMeter.goal: goal,
          StreamMeter.most: 20000,
        }),
      ];
      final meter = StreamMeter(isMine: true)..read(sent(0), Duration.zero);
      return meter.read(sent(2), const Duration(seconds: 2))!.limit;
    }

    expect(limit(kbps: 5800, goal: 6000), SendLimit.connection);
    expect(limit(kbps: 19000, goal: 20000), isNull);
    // Little moves, so it does not need more.
    expect(limit(kbps: 900, goal: 6000), isNull);
    expect(limit(kbps: 5800, goal: null), isNull);
  });

  test('what arrives by itself gives null for as long as nothing comes', () {
    fakeAsync((time) {
      final counts = StreamController<List<StatsReport>>.broadcast();
      final seen = <StreamDetails?>[];
      var isOver = false;
      void arrive() => counts.add([
        _report('outbound-rtp', {'bytesSent': 1000}),
      ]);
      measureCounts(counts.stream)
          .listen(seen.add, onDone: () => isOver = true);
      for (var second = 0; second < 5; second++) {
        arrive();
        time.elapse(const Duration(seconds: 1));
      }
      expect(seen, hasLength(5));
      expect(seen, everyElement(isNotNull));
      seen.clear();
      time.elapse(const Duration(seconds: 30));
      expect(seen.length, inInclusiveRange(11, 13));
      expect(seen, everyElement(isNull));
      arrive();
      time.flushMicrotasks();
      expect(seen.last, isNotNull);
      unawaited(counts.close());
      time.flushMicrotasks();
      expect(isOver, isTrue);
      expect(time.pendingTimers, isEmpty);

      final others = StreamController<List<StatsReport>>.broadcast();
      unawaited(measureCounts(others.stream).listen((_) {}).cancel());
      time.flushMicrotasks();
      expect(others.hasListener, isFalse);
      expect(time.pendingTimers, isEmpty);
    });
  });

  test('it asks only while someone listens, and survives an error', () {
    fakeAsync((time) {
      var asked = 0;
      final seen = <StreamDetails?>[];
      final stream = measureStream(
        isMine: false,
        reports: () async {
          if (++asked == 2) throw StateError('rebuilding');
          return _incoming(asked);
        },
      );
      time.elapse(const Duration(seconds: 5));
      expect(asked, 0);
      final listening = stream.listen(seen.add);
      time.elapse(const Duration(milliseconds: 3500));
      expect(asked, 4);
      expect(
        [for (final one in seen) one == null],
        [false, true, false, false],
      );
      listening.cancel();
      time.elapse(const Duration(seconds: 5));
      expect(asked, 4);
      expect(time.pendingTimers, isEmpty);
    });
  });
}
