import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/permissions/timeouts.dart';
import 'package:null9/screens/slow_mode.dart';
import 'package:null9/state/slow_wait.dart';

void main() {
  var every = 30;
  late SlowWait wait;
  setUp(() {
    every = 30;
    wait = SlowWait(() => every);
  });

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
    body(async);
    wait.dispose();
  });

  test('counts down from sending until the next message', () {
    run((async) {
      expect(wait.isOn, isFalse);
      wait.start();
      expect(wait.left, 30);
      async.elapse(const Duration(seconds: 6));
      expect(wait.left, 24);
      async.elapse(const Duration(seconds: 24));
      expect((wait.left, wait.isOn), (0, false));
      expect(async.periodicTimerCount, 0);
    });
  });

  test('is never on for someone who is not slowed', () {
    run((async) {
      every = 0;
      wait
        ..start()
        ..refused(20)
        ..tell(20, seq: 1);
      expect(wait.isOn, isFalse);
    });
  });

  test('ends for someone who is no longer slowed', () {
    run((async) {
      wait.start();
      every = 0;
      expect(wait.isOn, isFalse);
    });
  });

  test('starts from what the server says when it refuses', () {
    run((async) {
      wait
        ..start()
        ..refused(12);
      expect(wait.left, 12);
    });
  });

  test('is over at once when the message did not go for another reason', () {
    run((async) {
      wait
        ..start()
        ..stop();
      expect(wait.isOn, isFalse);
    });
  });

  test('believes the server, unless it answered before the message', () {
    run((async) {
      wait.tell(100, seq: 5);
      expect(wait.left, 100);
      wait.tell(0, seq: 6);
      expect(wait.isOn, isFalse);
      // Nobody knows yet whether the server had the message then.
      wait
        ..start()
        ..tell(0, seq: 8);
      expect(wait.left, 30);
      wait
        ..start(seq: 9)
        ..tell(0, seq: 8);
      expect(wait.left, 30);
      wait.tell(3, seq: 9);
      expect(wait.left, 3);
    });
  });

  test('an old message heard again starts nothing', () {
    run((async) {
      wait
        ..tell(0, seq: 9)
        ..start(seq: 8);
      expect(wait.isOn, isFalse);
    });
  });

  test('says how long in words, and above a minute in minutes', () {
    expect(leftText(1), '1 second');
    expect(leftText(24), '24 seconds');
    expect(leftText(60), '60 seconds');
    expect(leftText(61), '2 minutes');
    expect(leftText(21600), '360 minutes');
    expect(secondsText(45), '45 seconds');
    expect(secondsText(60), '1 minute');
    expect(secondsText(90), '1 minute 30 seconds');
    expect(secondsText(3600), '1 hour');
    expect(secondsText(21600), '6 hours');
  });
}
