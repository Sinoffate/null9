import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/share_check/upload_check.dart';

/// A connection that sends [kbps] and lets the rest wait, as a home router does.
class _Link {
  _Link(this.time, this.kbps, {this.there = const Duration(milliseconds: 30)});

  final FakeAsync time;
  int kbps;
  final Duration there;
  final sent = <int>[];
  Duration longestWait = Duration.zero;

  /// Holds up the test with this number, once.
  int? slowTest;
  ApiException? error;
  int failsFrom = 0;

  Future<void> send(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  }) async {
    if (error case final error? when sent.length >= failsFrom) throw error;
    sent.add(0);
    final number = sent.length - 1;
    var isFreeAt = time.elapsed;
    final arrives = () async {
      await for (final part in content) {
        sent[number] += part.length;
        if (isFreeAt < time.elapsed) isFreeAt = time.elapsed;
        isFreeAt += Duration(microseconds: part.length * 8000 ~/ kbps);
        final wait = isFreeAt - time.elapsed;
        if (wait > longestWait) longestWait = wait;
      }
      if (number == slowTest) isFreeAt += const Duration(milliseconds: 60);
      await Future<void>.delayed(isFreeAt - time.elapsed + there);
    }();
    await Future.any([
      arrives,
      stopped.then((_) => throw ApiException.offline),
    ]);
  }
}

void main() {
  (UploadSpeed?, _Link, Duration) check(
    int kbps, {
    Duration there = const Duration(milliseconds: 30),
    void Function(_Link link)? change,
  }) => fakeAsync((time) {
    final link = _Link(time, kbps, there: there);
    change?.call(link);
    UploadSpeed? speed;
    Duration? took;
    UploadCheck(
      link.send,
      stopwatch: time.getClock(DateTime(2026)).stopwatch,
    ).run().then((found) {
      speed = found;
      took = time.elapsed;
    });
    time.elapse(const Duration(seconds: 30));
    expect(took, isNotNull, reason: 'the check ended');
    return (speed, link, took!);
  });

  for (final kbps in [1000, 2500, 5000, 12000, 20000, 40000]) {
    for (final milliseconds in [2, 30, 120]) {
      test('finds $kbps kbps, $milliseconds ms away', () {
        final (speed, link, took) = check(
          kbps,
          there: Duration(milliseconds: milliseconds),
        );
        expect(speed!.kbps, closeTo(kbps, kbps * 0.2));
        expect(speed.isAtLeast, isFalse);
        expect(took, lessThan(const Duration(seconds: 5)));
        // Voice waits behind the filler, so this has to stay short.
        expect(link.longestWait, lessThan(const Duration(milliseconds: 180)));
      });
    }
  }

  test('stops at the speed that is enough for any share', () {
    final (speed, link, took) = check(1000000);
    expect(speed!.kbps, UploadCheck.speeds.last);
    expect(speed.isAtLeast, isTrue);
    expect(took, lessThan(const Duration(seconds: 3)));
    expect(link.sent.every((bytes) => bytes <= 1000000), isTrue);
    expect(
      link.sent.reduce((a, b) => a + b),
      lessThan(3000000),
      reason: 'the server allows twice this at the very least',
    );
  });

  test('a moment of bad luck does not count', () {
    final (speed, _, _) = check(1000000, change: (link) => link.slowTest = 5);
    expect(speed!.isAtLeast, isTrue);
  });

  test('a connection that hardly moves gives a very low speed', () {
    final (speed, _, took) = check(20);
    expect(speed!.kbps, lessThan(200));
    expect(took, lessThan(const Duration(seconds: 5)));
  });

  test('a server that refuses leaves what was found until then', () {
    const refused = ApiException(ApiProblem.tooFast, 'Slow down.');
    final (none, _, _) = check(9000, change: (link) => link.error = refused);
    expect(none, isNull);
    final (some, _, _) = check(
      1000000,
      change: (link) => link
        ..error = refused
        ..failsFrom = 5,
    );
    expect(some!.kbps, UploadCheck.speeds[1]);
  });

  test('stopping ends it at once and sends nothing more', () {
    fakeAsync((time) {
      final link = _Link(time, 1000000);
      final check = UploadCheck(
        link.send,
        stopwatch: time.getClock(DateTime(2026)).stopwatch,
      );
      var isDone = false;
      UploadSpeed? speed;
      check.run().then((found) {
        speed = found;
        isDone = true;
      });
      time.elapse(const Duration(milliseconds: 500));
      expect(isDone, isFalse);
      check.stop();
      time.flushMicrotasks();
      expect(isDone, isTrue);
      expect(speed, isNull);
      time.elapse(const Duration(milliseconds: 20));
      final sent = [...link.sent];
      time.elapse(const Duration(seconds: 10));
      expect(link.sent, sent);
      expect(time.pendingTimers, isEmpty);
    });
  });
}
