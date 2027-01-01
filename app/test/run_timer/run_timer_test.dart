import 'package:flutter_test/flutter_test.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/run_timer.dart';

Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  final run = Run(
    id: 'a',
    name: 'Lantern Road',
    splits: const ['Harbor', 'Bridge', 'Lamp'],
    bests: [s(10), s(20), s(30)],
  );
  late Duration now;
  late List<Run> kept;
  late RunTimer timer;
  late int changes;

  void open(Run run) {
    now = s(100);
    kept = [];
    changes = 0;
    timer = RunTimer(run, keep: kept.add, now: () => now)
      ..addListener(() => changes++);
    addTearDown(timer.dispose);
  }

  /// Splits this long after the start.
  void splitAt(num seconds) {
    now = s(100 + seconds);
    timer.startOrSplit();
  }

  setUp(() => open(run));

  test('stands at zero until the first press', () {
    now = s(150);
    expect(timer.phase, RunPhase.ready);
    expect(timer.elapsed, Duration.zero);
    expect(timer.current, isNull);
    timer.startOrSplit();
    now = s(152.5);
    expect(timer.phase, RunPhase.running);
    expect(timer.elapsed, s(2.5));
    expect(timer.current, 0);
    expect(changes, 1);
  });

  test('each press after that ends a split, and the last one the run', () {
    splitAt(0);
    splitAt(9);
    expect(timer.times, [s(9)]);
    expect(timer.current, 1);
    splitAt(21);
    splitAt(29);
    expect(timer.phase, RunPhase.finished);
    expect(timer.current, isNull);
    expect(timer.times, [s(9), s(21), s(29)]);
    now = s(500);
    expect(timer.elapsed, s(29));
  });

  test('says how far ahead or behind each split was', () {
    splitAt(0);
    expect(timer.lastSplit, isNull);
    splitAt(9);
    expect(timer.lastSplit, (time: s(9), best: s(10)));
    splitAt(21);
    expect(timer.lastSplit, (time: s(21), best: s(20)));
  });

  test('a finished run is kept at once', () {
    splitAt(0);
    splitAt(9);
    splitAt(21);
    expect(kept, isEmpty);
    splitAt(29);
    expect(timer.isNewBest, isTrue);
    expect(kept.single.bests, [s(9), s(20), s(29)]);
    // The differences still are to the times from before.
    expect(timer.lastSplit, (time: s(29), best: s(30)));
  });

  test('a time is the same after a restart, which only keeps thousandths', () {
    open(Run(id: 'a', name: 'x'));
    splitAt(0);
    now += const Duration(microseconds: 7000999);
    timer.startOrSplit();
    expect(timer.elapsed, s(7));
    expect(Run.fromJson('a', kept.single.toJson()), kept.single);
  });

  test('a slower run is no new best, but keeps its faster splits', () {
    splitAt(0);
    splitAt(9);
    splitAt(21);
    splitAt(31);
    expect(timer.isNewBest, isFalse);
    expect(kept.single.bests, [s(9), s(20), s(30)]);
  });

  test('the first finished run is a new best', () {
    open(Run(id: 'a', name: 'x'));
    splitAt(0);
    expect(timer.isNewBest, isFalse);
    splitAt(7);
    expect(timer.isNewBest, isTrue);
  });

  group('undo', () {
    test('takes back a split, and the time goes on', () {
      splitAt(0);
      splitAt(9);
      timer.undo();
      now = s(112);
      expect(timer.times, isEmpty);
      expect(timer.current, 0);
      expect(timer.elapsed, s(12));
    });

    test('does nothing before the first split', () {
      timer.undo();
      expect(timer.phase, RunPhase.ready);
      splitAt(0);
      timer.undo();
      expect(timer.phase, RunPhase.running);
      expect(changes, 1);
    });

    test('takes back the end, with the best times that came from it', () {
      splitAt(0);
      splitAt(9);
      splitAt(19);
      splitAt(25);
      now = s(127);
      timer.undo();
      expect(timer.phase, RunPhase.running);
      expect(timer.elapsed, s(27));
      expect(kept.last, run);
      splitAt(31);
      expect(kept.last.bests, [s(9), s(19), s(30)]);
    });

    test('takes back a stop, and no split with it', () {
      splitAt(0);
      splitAt(9);
      timer
        ..stop()
        ..keepBestSplits()
        ..undo();
      now = s(115);
      expect(timer.phase, RunPhase.running);
      expect(timer.times, [s(9)]);
      expect(timer.elapsed, s(15));
      expect(kept.last, run);
    });
  });

  group('stop', () {
    test('ends the run early, and keeps nothing without being asked', () {
      splitAt(0);
      splitAt(9);
      now = s(112);
      timer.stop();
      now = s(200);
      expect(timer.phase, RunPhase.stopped);
      expect(timer.elapsed, s(12));
      expect(timer.isNewBest, isFalse);
      expect(kept, isEmpty);
    });

    test('the faster splits can still be kept', () {
      splitAt(0);
      splitAt(9);
      splitAt(21);
      timer.stop();
      expect(timer.fasterSplits, [0]);
      timer.keepBestSplits();
      expect(kept.single.bests, [s(9), s(20), s(30)]);
    });

    test('ends a run without splits as a stopwatch does', () {
      open(Run(id: 'a', name: 'x'));
      splitAt(0);
      now = s(107);
      timer.stop();
      expect(timer.phase, RunPhase.finished);
      expect(kept.single.best, s(7));
    });

    test('does nothing unless the run is on', () {
      timer.stop();
      expect(timer.phase, RunPhase.ready);
      splitAt(0);
      splitAt(9);
      splitAt(19);
      splitAt(29);
      timer.stop();
      expect(timer.phase, RunPhase.finished);
    });
  });

  test('a press after the end changes nothing, so a run is not lost', () {
    splitAt(0);
    timer.stop();
    splitAt(50);
    expect(timer.phase, RunPhase.stopped);
    expect(timer.elapsed, Duration.zero);
  });

  test('once more compares with the best times that were kept', () {
    splitAt(0);
    splitAt(9);
    splitAt(21);
    splitAt(29);
    timer.again();
    expect(timer.phase, RunPhase.ready);
    expect(timer.times, isEmpty);
    expect(timer.elapsed, Duration.zero);
    expect(timer.run.bests, [s(9), s(20), s(29)]);
  });

  test('once more after a stop leaves out what was not kept', () {
    splitAt(0);
    splitAt(9);
    timer
      ..stop()
      ..again();
    expect(timer.run, run);
  });

  test('measures by itself', () async {
    final real = RunTimer(run, keep: (_) {})..startOrSplit();
    addTearDown(real.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      real.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 15)),
    );
    expect(real.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
