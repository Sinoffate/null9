import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/voice_input/voice_gate.dart';
import 'package:null9/voice_input/voice_settings.dart';

import 'fake_watcher.dart';

void main() {
  late StreamController<double> level;
  late FakeWatcher watcher;
  late List<bool> calls;
  late VoiceGate gate;
  late bool isForSoftVoice;

  const talkKey = VoiceSettings(
    mode: VoiceMode.pushToTalk,
    talkKey: HoldKey.f9,
  );
  const voice = VoiceSettings(threshold: 0.2);

  void run(VoiceSettings settings, void Function(FakeAsync) body) {
    fakeAsync((async) {
      level = StreamController<double>.broadcast(sync: true);
      watcher = FakeWatcher();
      calls = [];
      gate = VoiceGate(
        setOpen: calls.add,
        level: level.stream,
        talkKeyWatcher: watcher,
        isForSoftVoice: () => isForSoftVoice,
      );
      isForSoftVoice = false;
      gate.apply(settings);
      async.flushMicrotasks();
      expect(calls, isEmpty, reason: 'it starts closed');
      body(async);
    });
  }

  group('push to talk', () {
    test('is open while the key is held, and ignores loudness', () {
      run(talkKey, (async) {
        expect(watcher.watching, HoldKey.f9);
        level.add(1);
        expect(calls, isEmpty);
        watcher.hold(true);
        expect(calls, [true]);
        async.elapse(const Duration(minutes: 1));
        expect(calls, [true]);
        watcher.hold(false);
        async.elapse(VoiceGate.keyTail);
        expect(calls, [true, false]);
      });
    });

    test('pressing again right away does not close in between', () {
      run(talkKey, (async) {
        watcher.hold(true);
        watcher.hold(false);
        async.elapse(VoiceGate.keyTail ~/ 2);
        watcher.hold(true);
        async.elapse(const Duration(seconds: 5));
        expect(calls, [true]);
      });
    });

    test('stays closed without a key', () {
      run(const VoiceSettings(mode: VoiceMode.pushToTalk), (async) {
        level.add(1);
        async.elapse(const Duration(seconds: 1));
        expect(watcher.watching, isNull);
        expect(calls, isEmpty);
      });
    });

    test('is open while the button on the screen is held', () {
      run(const VoiceSettings(mode: VoiceMode.pushToTalk), (async) {
        gate.hold(true);
        async.elapse(const Duration(minutes: 1));
        expect(calls, [true]);
        gate.hold(false);
        async.elapse(VoiceGate.keyTail);
        expect(calls, [true, false]);
      });
    });

    test('closes only when both the key and the button are let go', () {
      for (final keyFirst in [true, false]) {
        run(talkKey, (async) {
          watcher.hold(true);
          gate.hold(true);
          keyFirst ? watcher.hold(false) : gate.hold(false);
          async.elapse(const Duration(seconds: 1));
          expect(calls, [true]);
          keyFirst ? gate.hold(false) : watcher.hold(false);
          async.elapse(VoiceGate.keyTail);
          expect(calls, [true, false]);
        });
      }
    });

    test(
      'closes at once when the button is taken away, unless the key is held',
      () {
        run(talkKey, (async) {
          gate.hold(true);
          gate.letGo();
          expect(calls, [true, false]);
          watcher.hold(true);
          gate.hold(true);
          gate.letGo();
          async.elapse(const Duration(seconds: 1));
          expect(calls, [true, false, true]);
          watcher.hold(false);
          async.elapse(VoiceGate.keyTail);
          expect(calls, [true, false, true, false]);
        });
      },
    );

    test('forgets a held button when it stops or starts again', () {
      run(talkKey, (async) {
        gate.hold(true);
        gate.stop();
        expect(calls, [true, false]);
        gate.hold(true);
        gate.apply(talkKey);
        async.flushMicrotasks();
        expect(calls, [true, false], reason: 'nothing opens by itself');
        watcher.hold(true);
        watcher.hold(false);
        async.elapse(VoiceGate.keyTail);
        expect(calls, [true, false, true, false]);
      });
    });
  });

  group('voice activation', () {
    test('ignores the button on the screen', () {
      run(voice, (async) {
        gate.hold(true);
        async.elapse(const Duration(seconds: 1));
        expect(calls, isEmpty);
      });
    });

    test('opens at the chosen level and closes after a pause', () {
      run(voice, (async) {
        level.add(0.19);
        expect(calls, isEmpty);
        level.add(0.2);
        expect(calls, [true]);
        async.elapse(VoiceGate.voiceTail ~/ 2);
        level.add(0.5);
        async.elapse(VoiceGate.voiceTail ~/ 2);
        expect(calls, [true], reason: 'a short pause keeps it open');
        level.add(0);
        async.elapse(VoiceGate.voiceTail);
        expect(calls, [true, false]);
      });
    });

    test('opens at a quieter sound for a soft voice', () {
      run(voice, (async) {
        level.add(0.051);
        expect(calls, isEmpty);
        isForSoftVoice = true;
        level.add(0.049);
        expect(calls, isEmpty);
        level.add(0.051);
        expect(calls, [true]);
        isForSoftVoice = false;
        async.elapse(VoiceGate.voiceTail);
        level.add(0.051);
        expect(calls, [true, false], reason: 'the choice from before counts');
      });
    });

    test('closes when the level stops coming', () {
      run(voice, (async) {
        level.add(1);
        async.elapse(const Duration(seconds: 1));
        expect(calls, [true, false]);
      });
    });
  });

  test('changing the mode or stopping closes at once', () {
    run(voice, (async) {
      level.add(1);
      gate.apply(talkKey);
      expect(calls, [true, false]);
      async.flushMicrotasks();
      watcher.hold(true);
      gate.stop();
      expect(calls, [true, false, true, false]);
      async.elapse(const Duration(seconds: 1));
      level.add(1);
      expect(calls, [true, false, true, false]);
      expect(watcher.watching, isNull);
    });
  });

  test('only the last of two quick changes counts', () {
    run(talkKey, (async) {
      gate.apply(voice);
      gate.apply(talkKey);
      async.flushMicrotasks();
      level.add(1);
      expect(calls, isEmpty);
      watcher.hold(true);
      expect(calls, [true]);
    });
  });
}
