import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/timer/call_timer.dart';
import 'package:null9/timer/server_clock.dart';

const minute = 60 * 1000;

void main() {
  CallTimer timer(TimerPlan plan) =>
      CallTimer(by: 'ann', startedAt: 1000, plan: plan);

  test('counts down to the very end', () {
    final it = timer(const TimerPlan(round: Duration(minutes: 1)));
    expect(clockText(it.at(1000).seconds), '1:00');
    expect(it.at(1000 + minute ~/ 2).part, 0.5);
    final last = it.at(1000 + minute - 1);
    expect((last.phase, clockText(last.seconds)), (TimerPhase.round, '0:01'));
    expect(it.at(1000 + minute).phase, TimerPhase.over);
    expect(it.at(1000 + minute + 500).since, const Duration(milliseconds: 500));
    // The clock can be a little off.
    expect(it.at(0).seconds, 60);
  });

  test('has a break between two rounds, and none after the last', () {
    const plan = TimerPlan(
      round: Duration(minutes: 25),
      pause: Duration(minutes: 5),
      rounds: 3,
    );
    expect(plan.length, const Duration(minutes: 85));
    final it = timer(plan);
    (TimerPhase, int) at(int minutes) {
      final now = it.at(1000 + minutes * minute);
      return (now.phase, now.number);
    }

    expect(at(24), (TimerPhase.round, 1));
    expect(at(25), (TimerPhase.pause, 1));
    expect(at(30), (TimerPhase.round, 2));
    expect(at(84), (TimerPhase.round, 3));
    expect(at(85), (TimerPhase.over, 3));
  });

  test('can go from round to round without a break', () {
    final it = timer(
      const TimerPlan(round: Duration(minutes: 1), rounds: 2, name: 'Chess'),
    );
    final now = it.at(1000 + minute);
    expect((now.phase, now.number), (TimerPhase.round, 2));
    expect(it.plan.titleOf(2), 'Chess 2 of 2');
  });

  test('does not trust what a server sends', () {
    final it = CallTimer.fromJson({
      'by': 'ann',
      'started_at': 0,
      'round_seconds': 0,
      'break_seconds': -5,
      'rounds': 1 << 40,
      'name': 'x' * 500,
    });
    expect(it.plan.round, TimerPlan.shortestRound);
    expect(it.plan.pause, Duration.zero);
    expect(it.plan.rounds, TimerPlan.mostRounds);
    expect(it.plan.name, hasLength(TimerPlan.longestName));
  });

  test('says the time in digits and in words', () {
    expect(clockText(9), '0:09');
    expect(clockText(3900), '1:05:00');
    expect(spokenTime(702), '11 minutes 42 seconds');
    expect(spokenTime(3601), '1 hour 1 second');
    expect(spokenTime(0), '0 seconds');
  });

  group("The server's clock", () {
    test('counts for a device whose own clock is wrong', () async {
      // Nothing here ever asks the device what time it is.
      var server = 5000000;
      var elapsed = Duration.zero;
      void pass(int ms) {
        server += ms;
        elapsed += Duration(milliseconds: ms);
      }

      final waits = [900, 40, 300, 700, 80];
      final clock = ServerClock(() async {
        final wait = waits.removeAt(0);
        // All of the delay is on the way back, which is the worst case.
        final answer = server;
        pass(wait);
        return answer;
      }, elapsed: () => elapsed);
      expect(clock.now, isNull);
      expect(await clock.measure(), isTrue);
      expect(waits, isEmpty);
      expect((clock.now! - server).abs(), lessThanOrEqualTo(20));
      pass(3600000);
      expect((clock.now! - server).abs(), lessThanOrEqualTo(20));
    });

    test('keeps what it knew while the server does not answer', () async {
      var isDown = false;
      final clock = ServerClock(
        () async =>
            isDown ? throw const ApiException(ApiProblem.offline, 'No') : 7000,
        elapsed: () => Duration.zero,
      );
      await clock.measure();
      isDown = true;
      expect(await clock.measure(), isFalse);
      expect(clock.now, 7000);
    });

    test('is measured once when two ask together', () async {
      var asked = 0;
      final clock = ServerClock(() async => ++asked);
      await Future.wait([clock.measure(), clock.measure()]);
      expect(asked, 5);
    });
  });
}
