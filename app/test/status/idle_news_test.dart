import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/status/idle_news.dart';

class _Device {
  _Device(this.time) {
    news = IdleNews(
      (
        changes: isShared,
        isShared: () => isShared.value,
        read: () async {
          readings++;
          final since = lastInput;
          return since == null ? null : time.elapsed - since;
        },
      ),
      isWatching: () => isWatching,
      send: (Json message) {
        expect(message.keys, ['type', 'idle']);
        sent.add(message['idle']! as bool);
      },
    );
  }

  final FakeAsync time;
  final isShared = ValueNotifier(true);
  late final IdleNews news;
  final sent = <bool>[];
  bool isWatching = false;
  int readings = 0;

  /// Null where the system does not say.
  Duration? lastInput = Duration.zero;

  void use() => lastInput = time.elapsed;
  void wait({int minutes = 0, int seconds = 0}) =>
      time.elapse(Duration(minutes: minutes, seconds: seconds));
}

void main() {
  void run(String about, void Function(_Device device) body) => test(
    about,
    () => fakeAsync((time) {
      final device = _Device(time);
      body(device);
      device.news.dispose();
      expect(time.pendingTimers, isEmpty);
    }),
  );

  run('says so after 10 minutes, and soon after the first key', (device) {
    device.wait(minutes: 9, seconds: 50);
    expect(device.sent, isEmpty);
    device.wait(seconds: 15);
    expect(device.sent, [true]);
    device
      ..wait(minutes: 30)
      ..use()
      ..wait(seconds: 6);
    expect(device.sent, [true, false]);
    device.wait(minutes: 9, seconds: 45);
    expect(device.sent, [true, false]);
    device.wait(seconds: 20);
    expect(device.sent, [true, false, true]);
  });

  run('reads nothing and says nothing while it is off', (device) {
    device.isShared.value = false;
    device.wait(minutes: 60);
    expect(device.readings, 0);
    expect(device.sent, isEmpty);

    device.isShared.value = true;
    device.wait(minutes: 11);
    expect(device.sent, [true]);
    // Turning it off counts at once.
    device.isShared.value = false;
    expect(device.sent, [true, false]);
  });

  run('counts talking and watching as use', (device) {
    device
      ..isWatching = true
      ..wait(minutes: 30);
    expect(device.sent, isEmpty);
    device
      ..isWatching = false
      ..wait(minutes: 9);
    device.news.used();
    device.wait(minutes: 9);
    expect(device.sent, isEmpty);
    device.wait(minutes: 2);
    expect(device.sent, [true]);
    device.news.used();
    expect(device.sent, [true, false]);
  });

  run('never counts a system that does not say', (device) {
    device
      ..lastInput = null
      ..wait(minutes: 30);
    expect(device.sent, isEmpty);
    // And asks it only once a minute.
    expect(device.readings, lessThan(25));
  });

  run('says it again on a new connection', (device) {
    device.news.reconnected();
    expect(device.sent, isEmpty);
    device.wait(minutes: 11);
    device.news.reconnected();
    expect(device.sent, [true, true]);
  });
}
