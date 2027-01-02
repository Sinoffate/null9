import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/night_voice.dart';

import 'fake_voice_lift.dart';

void main() {
  late FakeVoiceLift lift;
  late NightVoice night;
  late List<bool> changes;
  setUp(() {
    changes = [];
    night = NightVoice(
      lift: lift = FakeVoiceLift(),
      onChanged: () => changes.add(night.isOn),
    );
  });

  test('goes on and off', () {
    fakeAsync((async) {
      night
        ..turnOn()
        ..turnOn();
      expect(night.state.value, NightVoiceState.on);
      expect(lift.starts, 1);
      night
        ..turnOff()
        ..turnOff();
      expect(night.state.value, NightVoiceState.off);
      expect(lift.isRunning, isFalse);
      expect(changes, [true, false]);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('says when others hear the room, and when not any more', () {
    fakeAsync((async) {
      night.turnOn();
      lift.isRoomLoud = true;
      async.elapse(const Duration(seconds: 1));
      expect(night.state.value, NightVoiceState.loudRoom);
      lift.isRoomLoud = false;
      async.elapse(const Duration(seconds: 1));
      expect(night.state.value, NightVoiceState.on);
      expect(changes, [true], reason: 'it was on all the time');
      night.turnOff();
    });
  });

  test('says that it did not start, and can try again', () {
    fakeAsync((async) {
      lift.works = false;
      night.turnOn();
      expect(night.state.value, NightVoiceState.failed);
      expect(changes, isEmpty);
      lift.works = true;
      night.turnOn();
      expect(night.state.value, NightVoiceState.on);
      night.turnOff();
    });
  });

  test('stops when it fails later', () {
    fakeAsync((async) {
      night.turnOn();
      lift.hasFailed = true;
      async.elapse(const Duration(seconds: 1));
      expect(night.state.value, NightVoiceState.stopped);
      expect(lift.isRunning, isFalse);
      expect(changes, [true, false]);
      expect(async.pendingTimers, isEmpty);
      night.turnOff();
      expect(night.state.value, NightVoiceState.off);
    });
  });

  test('does nothing where it can not run', () {
    lift.isSupported = false;
    night.turnOn();
    expect(night.state.value, NightVoiceState.off);
    expect(lift.starts, 0);
  });
}
