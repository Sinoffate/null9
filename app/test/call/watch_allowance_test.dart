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
    int pictures = 1,
    int sharp = 0,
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
        pictures: pictures,
        sharp: sharp,
      );
    }
  }

  test('a share goes on while the voice is as usual', () {
    hear(looks: 5, delay: 60, loss: 0.02, pictures: 0);
    hear(looks: 100, delay: 90, loss: 0.04);
    expect(allowance.paused, 0);
  });

  test('a share pauses when the voice gets lost or slow', () {
    for (final (delay, loss) in [(30, 0.2), (300, 0.0)]) {
      allowance = WatchAllowance();
      hear(looks: 5, pictures: 0);
      hear(looks: 3);
      hear(delay: delay, loss: loss);
      // One bad moment can be anything.
      expect(allowance.paused, 0);
      hear(delay: delay, loss: loss);
      expect(allowance.paused, 1);
    }
  });

  test('a light picture comes first, and goes last', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3, sharp: 1);
    expect((allowance.isLighter, allowance.paused), (true, 0));
    hear(looks: 2, loss: 0.3);
    expect((allowance.isLighter, allowance.paused), (true, 1));
    hear(looks: 8);
    expect((allowance.isLighter, allowance.paused), (true, 0));
    hear(looks: 8);
    expect((allowance.isLighter, allowance.paused), (false, 0));
    // None of them has a light size.
    hear(looks: 2, loss: 0.3);
    expect((allowance.isLighter, allowance.paused), (false, 1));
  });

  test('it comes back later, and later still if that was too early', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3);
    hear(looks: 6);
    expect(allowance.paused, 1);
    hear(looks: 2);
    expect(allowance.paused, 0);

    hear(looks: 2, loss: 0.3);
    hear(looks: 14);
    expect(allowance.paused, 1);
    hear(looks: 2);
    expect(allowance.paused, 0);

    // After a good minute, it is as if nothing had happened.
    hear(looks: 31);
    hear(looks: 2, loss: 0.3);
    hear(looks: 8);
    expect(allowance.paused, 0);
  });

  test('a voice that stays bad without the share is not its fault', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3, delay: 300);
    hear(looks: 7, loss: 0.3, delay: 300);
    expect(allowance.paused, 1);
    hear(looks: 1, loss: 0.3, delay: 300);
    expect(allowance.paused, 0);
    // This is how the connection is now.
    hear(looks: 50, loss: 0.3, delay: 300);
    expect(allowance.paused, 0);
  });

  test('nothing is paused without a share', () {
    hear(looks: 5);
    hear(looks: 2, loss: 0.3);
    hear(pictures: 0);
    expect(allowance.paused, 0);
  });

  test('several pause by halves, and come back one by one', () {
    hear(looks: 5, pictures: 4);
    hear(looks: 2, loss: 0.3, pictures: 4);
    expect(allowance.paused, 2);
    // That was enough.
    hear(looks: 7, pictures: 4);
    expect(allowance.paused, 2);
    hear(pictures: 4);
    expect(allowance.paused, 1);
    hear(looks: 8, pictures: 4);
    expect(allowance.paused, 0);

    hear(looks: 2, loss: 0.3, pictures: 4);
    hear(looks: 2, loss: 0.3, pictures: 4);
    expect(allowance.paused, 3);
    hear(looks: 2, loss: 0.3, pictures: 4);
    expect(allowance.paused, 4);
  });

  test('none comes back while the voice suffers from the others', () {
    hear(looks: 5, pictures: 2);
    hear(looks: 2, loss: 0.3, pictures: 2);
    expect(allowance.paused, 1);
    hear(looks: 7, pictures: 2);
    hear(loss: 0.3, pictures: 2);
    expect(allowance.paused, 1);
    hear(loss: 0.3, pictures: 2);
    expect(allowance.paused, 2);
  });

  test('a paused one that is closed waits no more', () {
    hear(looks: 5, pictures: 2);
    hear(looks: 4, loss: 0.3, pictures: 2);
    expect(allowance.paused, 2);
    hear(pictures: 1);
    expect(allowance.paused, 1);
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
        pictures: 1,
      );
    }
    expect(allowance.paused, 0);
  });
}
