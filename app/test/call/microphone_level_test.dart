import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/microphone_level.dart';
import 'package:null9/call/microphone_use.dart';

class _FakeMicrophone extends Fake implements GatedMicrophone {
  void Function(double level)? onLevel;
  int listens = 0;

  @override
  Future<void> Function() listenToLevel(void Function(double level) onLevel) {
    listens++;
    this.onLevel = onLevel;
    return () async => this.onLevel = null;
  }
}

void main() {
  late _FakeMicrophone? microphone;
  late bool isMuted;
  late bool isReopening;
  late bool rests;
  late MicrophoneLevel level;
  setUp(() {
    microphone = _FakeMicrophone();
    isMuted = isReopening = false;
    rests = true;
    level = MicrophoneLevel(
      microphone: () => microphone,
      isMuted: () => isMuted,
      isReopening: () => isReopening,
      use: MicrophoneUse((now) => rests = now),
    );
  });

  test('listens only while someone wants to know', () async {
    level.follow();
    expect(microphone!.listens, 0);
    final got = <double>[];
    final first = level.shown.listen(got.add);
    final second = level.forVoice.listen(got.add);
    expect(microphone!.listens, 1);
    microphone!.onLevel!(0.5);
    await pumpEventQueue();
    expect(got, [0.5, 0.5]);
    await first.cancel();
    expect(microphone!.onLevel, isNotNull);
    await second.cancel();
    expect(microphone!.onLevel, isNull);
  });

  test('leaves out how much louder night voice makes it', () async {
    var lift = 1.0;
    level = MicrophoneLevel(
      microphone: () => microphone,
      isMuted: () => false,
      use: MicrophoneUse((_) {}),
      lift: () => lift,
    );
    final got = <double>[];
    level.forVoice.listen(got.add);
    microphone!.onLevel!(0.5);
    lift = 10;
    microphone!.onLevel!(0.5);
    await pumpEventQueue();
    expect(got, [0.5, 0.05]);
  });

  test('keeps the noise remover awake until nobody listens', () {
    fakeAsync((time) {
      final listening = level.shown.listen((_) {});
      time.elapse(MicrophoneUse.delay * 2);
      expect(rests, isFalse);
      listening.cancel();
      time.elapse(MicrophoneUse.delay);
      expect(rests, isTrue);
    });
  });

  test('lets it rest while muted, and wakes it at once after that', () {
    fakeAsync((time) {
      level.forVoice.listen((_) {});
      expect(rests, isFalse);
      isMuted = true;
      level.follow();
      time.elapse(MicrophoneUse.delay);
      expect(rests, isTrue);
      // Still listening, so that nothing has to start when the person unmutes.
      expect(microphone!.onLevel, isNotNull);
      isMuted = false;
      level.follow();
      expect(rests, isFalse);
      expect(microphone!.listens, 1);
    });
  });

  test('keeps it awake for the level on the screen, also while muted', () {
    fakeAsync((time) {
      isMuted = true;
      level.forVoice.listen((_) {});
      final shown = level.shown.listen((_) {});
      time.elapse(MicrophoneUse.delay * 2);
      expect(rests, isFalse);
      shown.cancel();
      time.elapse(MicrophoneUse.delay);
      expect(rests, isTrue);
    });
  });

  test('goes over to another microphone', () {
    final first = microphone!;
    level.shown.listen((_) {});
    microphone = _FakeMicrophone();
    level.follow();
    expect(first.onLevel, isNull);
    expect(microphone!.onLevel, isNotNull);
  });

  test('lets it rest without a microphone', () {
    fakeAsync((time) {
      level.shown.listen((_) {});
      microphone = null;
      level.lose();
      time.elapse(MicrophoneUse.delay);
      expect(rests, isTrue);
      microphone = _FakeMicrophone();
      level.follow();
      expect(rests, isFalse);
      expect(microphone!.onLevel, isNotNull);
    });
  });

  test('stops while the microphone opens again, and then goes on', () {
    fakeAsync((time) {
      level.shown.listen((_) {});
      isReopening = true;
      level.stop();
      level.follow();
      expect(microphone!.onLevel, isNull);
      time.elapse(MicrophoneUse.delay);
      expect(rests, isTrue);
      isReopening = false;
      level.follow();
      expect(rests, isFalse);
      expect(microphone!.listens, 2);
    });
  });
}
