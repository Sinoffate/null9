import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/headset/headset_choice.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_headset.dart';

void main() {
  late FakeCallService calls;
  late FakeHeadset system;
  late Settings settings;
  late HeadsetButtons buttons;
  late List<String> done;
  late bool isMutedByModerator;

  void run(
    void Function(FakeAsync time) body, {
    HeadsetChoice choice = const HeadsetChoice(use: HeadsetUse.mute),
    bool isPhone = false,
  }) => fakeAsync((time) {
    calls = FakeCallService();
    system = FakeHeadset(playIsInstead: isPhone);
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    choice.save(settings);
    done = [];
    isMutedByModerator = false;
    buttons =
        HeadsetButtons(
            calls: calls,
            system: system,
            settings: settings,
            withSign: (action) async {
              done.add(action == null ? 'only a sound' : 'mute with a sound');
              await action?.call();
            },
          )
          ..actions = (
            mute: () => isMutedByModerator
                ? null
                : () async => calls.state.value = CallState(
                    phase: CallPhase.inCall,
                    isMuted: !calls.state.value.isMuted,
                  ),
            leave: () async => done.add('leave'),
          );
    body(time);
    buttons.dispose();
    time.elapse(const Duration(minutes: 1));
  });

  void join({bool isMuted = false}) =>
      calls.state.value = CallState(phase: CallPhase.inCall, isMuted: isMuted);

  void wait(FakeAsync time) => time.elapse(HeadsetButtons.oncePer * 2);

  test('at first it asks the system for nothing', () {
    run((time) {
      join();
      expect(system.asked, isEmpty);
      system.press();
      time.flushMicrotasks();
      expect(done, isEmpty);
    }, choice: const HeadsetChoice());
  });

  test('it asks for the button only during a call', () {
    run((time) {
      expect(system.asked, isEmpty);
      calls.state.value = const CallState(phase: CallPhase.joining);
      expect(system.asked, isEmpty);
      join();
      expect(system.asked, ['call']);
      calls.state.value = const CallState();
      expect(system.asked, ['call', 'stop']);
      system.press();
      time.flushMicrotasks();
      expect(done, isEmpty);
    });
  });

  test('it does nothing without the switch for what comes later', () {
    run((time) {
      join();
      settings.triesLater = false;
      expect(system.asked, ['call', 'stop']);
    });
  });

  test('a press mutes, and the next one opens the microphone', () {
    run((time) {
      join();
      system.press();
      wait(time);
      expect(calls.state.value.isMuted, isTrue);
      expect(system.muted.last, isTrue);
      system.press();
      wait(time);
      expect(calls.state.value.isMuted, isFalse);
      expect(done, ['mute with a sound', 'mute with a sound']);
    });
  });

  test('a press that arrives twice counts once', () {
    run((time) {
      join();
      system
        ..press()
        ..press(isPlay: true)
        ..mute(true);
      time.flushMicrotasks();
      expect(calls.state.value.isMuted, isTrue);
      expect(done, hasLength(1));
    }, choice: const HeadsetChoice(use: HeadsetUse.mute, usesPlay: true));
  });

  test('someone muted by a moderator stays muted, and the system hears it', () {
    run((time) {
      join(isMuted: true);
      isMutedByModerator = true;
      final told = system.muted.length;
      system.mute(false);
      wait(time);
      expect(calls.state.value.isMuted, isTrue);
      expect(done, ['only a sound']);
      expect(system.muted.skip(told), [true]);
    });
  });

  test('being told what is so already never opens the microphone', () {
    run((time) {
      join(isMuted: true);
      system.mute(true);
      wait(time);
      expect(calls.state.value.isMuted, isTrue);
      calls.state.value = const CallState(phase: CallPhase.inCall);
      system.mute(false);
      wait(time);
      expect(calls.state.value.isMuted, isFalse);
      expect(done, isEmpty);
    });
  });

  test('the system hears about muting in the app', () {
    run((time) {
      join();
      join(isMuted: true);
      join();
      expect(system.muted, [false, true, false]);
    });
  });

  test('the play button does nothing until it is chosen', () {
    run((time) {
      join();
      system.press(isPlay: true);
      wait(time);
      expect(done, isEmpty);
      buttons.change(const HeadsetChoice(use: HeadsetUse.mute, usesPlay: true));
      expect(system.asked, ['call', 'play']);
      system.press(isPlay: true);
      wait(time);
      expect(done, ['mute with a sound']);
    });
  });

  test('it can leave the call, but not with a button for muting', () {
    run((time) {
      join();
      system.mute(true);
      wait(time);
      expect(done, isEmpty);
      system.press();
      wait(time);
      expect(done, ['leave']);
    }, choice: const HeadsetChoice(use: HeadsetUse.leave));
  });

  test('trying it changes nothing in the call', () {
    run((time) {
      join();
      buttons.tryButton();
      expect(system.asked, ['call', 'play']);
      expect(buttons.tried, HeadsetTry.waiting);
      system.press();
      time.flushMicrotasks();
      expect(buttons.tried, HeadsetTry.sentCall);
      expect(done, isEmpty);
      expect(calls.state.value.isMuted, isFalse);
      // Back to what was chosen.
      expect(system.asked, ['call', 'play', 'call']);
      buttons.endTry();
      expect(buttons.tried, HeadsetTry.no);
    });
  });

  test('trying it works outside a call, and ends by itself', () {
    run((time) {
      buttons.tryButton();
      expect(system.asked, ['play']);
      time.elapse(const Duration(seconds: 11));
      expect(buttons.tried, HeadsetTry.nothing);
      expect(system.asked, ['play', 'stop']);
    }, choice: const HeadsetChoice());
  });

  test('a phone waits for one button after the other', () {
    run((time) {
      buttons.tryButton();
      expect(system.asked, ['call']);
      time.elapse(const Duration(seconds: 16));
      expect(system.asked, ['call', 'play']);
      system.press(isPlay: true);
      time.flushMicrotasks();
      expect(buttons.tried, HeadsetTry.sentPlay);
      expect(system.asked, ['call', 'play', 'stop']);
    }, isPhone: true);
  });

  test('the choice is kept on this device', () {
    run((time) {
      const choice = HeadsetChoice(use: HeadsetUse.leave, usesPlay: true);
      buttons.change(choice);
      expect(HeadsetChoice.load(settings), choice);
      buttons.change(const HeadsetChoice());
      expect(HeadsetChoice.load(settings), const HeadsetChoice());
    });
  });
}
