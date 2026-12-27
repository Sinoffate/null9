import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/watch_allowance.dart';

void main() {
  late WatchAllowance allowance;
  late Duration now;
  late int received;
  late int lost;
  setUp(() {
    allowance = WatchAllowance();
    now = Duration.zero;
    received = lost = 0;
  });

  /// Two seconds of voice, a look at a time.
  void hear({
    int looks = 1,
    int delay = 30,
    double loss = 0,
    bool isWatching = true,
  }) {
    for (var i = 0; i < looks; i++) {
      now += const Duration(seconds: 2);
      lost += (100 * loss).round();
      received += 100 - (100 * loss).round();
      allowance.look(
        now: now,
        delay: Duration(milliseconds: delay),
        received: received,
        lost: lost,
        isWatching: isWatching,
      );
    }
  }

  test('a share goes on while the voice is as usual', () {
    hear(looks: 5, delay: 60, loss: 0.02, isWatching: false);
    hear(looks: 100, delay: 90, loss: 0.04);
    expect(allowance.isPaused, isFalse);
  });

  test('a share pauses when the voice gets lost or slow', () {
    for (final (delay, loss) in [(30, 0.2), (300, 0.0)]) {
      allowance = WatchAllowance();
      hear(looks: 5, isWatching: false);
      hear(looks: 3);
      hear(delay: delay, loss: loss);
      // One bad moment can be anything.
      expect(allowance.isPaused, isFalse);
      hear(delay: delay, loss: loss);
      expect(allowance.isPaused, isTrue);
    }
  });

  test('it comes back later, and later still if that was too early', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3);
    hear(looks: 6);
    expect(allowance.isPaused, isTrue);
    hear(looks: 2);
    expect(allowance.isPaused, isFalse);

    hear(looks: 2, loss: 0.3);
    hear(looks: 14);
    expect(allowance.isPaused, isTrue);
    hear(looks: 2);
    expect(allowance.isPaused, isFalse);

    // After a good minute, it is as if nothing had happened.
    hear(looks: 31);
    hear(looks: 2, loss: 0.3);
    hear(looks: 8);
    expect(allowance.isPaused, isFalse);
  });

  test('a voice that stays bad without the share is not its fault', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3, delay: 300);
    hear(looks: 7, loss: 0.3, delay: 300);
    expect(allowance.isPaused, isTrue);
    hear(looks: 1, loss: 0.3, delay: 300);
    expect(allowance.isPaused, isFalse);
    // This is how the connection is now.
    hear(looks: 50, loss: 0.3, delay: 300);
    expect(allowance.isPaused, isFalse);
  });

  test('nothing is paused without a share', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3);
    hear(isWatching: false);
    expect(allowance.isPaused, isFalse);
  });

  test('silence, and someone who leaves, are not a loss', () {
    hear(looks: 5);
    // The counts of whoever left are gone.
    received = lost = 0;
    hear(looks: 3);
    for (var i = 0; i < 5; i++) {
      now += const Duration(seconds: 2);
      allowance.look(
        now: now,
        delay: null,
        received: received,
        lost: lost,
        isWatching: true,
      );
    }
    expect(allowance.isPaused, isFalse);
  });
}
