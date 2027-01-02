import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_held_keys_watcher.dart';
import 'fake_hotkey_watcher.dart';

void main() {
  late FakeCallService calls;
  late FakeHotkeyWatcher watcher;
  late FakeHeldKeysWatcher held;
  late VoiceInput voice;
  late Hotkeys hotkeys;
  late List<HotkeyChoices> saved;
  late List<HotkeyUse> pressed;
  late List<(HoldTrigger?, String)> told;

  const ctrlM = Hotkey(HoldKey.m, ctrl: true);
  const f10 = Hotkey(HoldKey.f10);
  final muteOnly = const HotkeyChoices().having(HotkeyAction.mute, ctrlM);
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );

  void run(
    void Function(FakeAsync time) body, {
    HotkeyChoices? choices,
    VoiceSettings settings = const VoiceSettings(),
    bool asksForAllAtOnce = true,
  }) => fakeAsync((time) {
    calls = FakeCallService();
    watcher = FakeHotkeyWatcher();
    final talk = FakeWatcher();
    voice = voiceFor(calls, watcher: talk, settings: settings);
    saved = [];
    pressed = [];
    told = [];
    hotkeys = Hotkeys(
      voice: voice,
      watchers: KeyWatchers(
        talk: talk,
        held: held = FakeHeldKeysWatcher(),
        hotkeys: watcher,
        onChosen: asksForAllAtOnce
            ? ({required talkKey, required held, required hotkeys}) =>
                  told.add((talkKey, [...held.keys, ...hotkeys.keys].join(' ')))
            : null,
      ),
      save: saved.add,
      choices: choices ?? muteOnly,
    );
    hotkeys.presses.listen(pressed.add);
    body(time);
    hotkeys.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  void join(FakeAsync time) {
    voice.join(access);
    time.flushMicrotasks();
  }

  void leave(FakeAsync time) {
    calls.leave();
    time.flushMicrotasks();
  }

  test('watches only during a call, and only what works outside Null9', () {
    run((time) {
      time.flushMicrotasks();
      expect(watcher.starts, isEmpty);
      join(time);
      expect(watcher.watching, {'mute': ctrlM});
      watcher.press('mute');
      time.flushMicrotasks();
      expect(pressed, [HotkeyAction.mute]);
      leave(time);
      expect(watcher.watching, isNull);
    });
  });

  // A desktop on Wayland has to be asked for all keys at once.
  for (final asksForAll in [false, true]) {
    test('during a stream without a call, only the pause card works'
        '${asksForAll ? ', where all are asked for' : ''}', () {
      run((time) {
        final withCover = muteOnly.having(HotkeyAction.cover, f10);
        const all = {'mute': ctrlM, 'cover': f10};
        final outside = asksForAll ? all : {'cover': f10};
        hotkeys.change(withCover);
        time.flushMicrotasks();
        expect(watcher.watching, isNull);
        calls.streaming.state.value = const StreamState(
          phase: StreamPhase.live,
          channelId: 'here',
        );
        time.flushMicrotasks();
        expect(watcher.watching, outside);
        watcher
          ..press('cover')
          ..press('mute');
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.cover]);
        join(time);
        expect(watcher.watching, all);
        leave(time);
        expect(watcher.watching, outside);
        calls.streaming.state.value = const StreamState();
        time.flushMicrotasks();
        expect(watcher.watching, isNull);
      }, asksForAllAtOnce: asksForAll);
    });
  }

  for (final asksForAll in [true, false]) {
    test('the key for the zoom also works during a stream without a call'
        '${asksForAll ? ', where all are asked for' : ''}', () {
      run((time) {
        final holds = <(HotkeyUse, HeldSign)>[];
        hotkeys.holds.listen(holds.add);
        hotkeys.change(
          muteOnly
              .having(HotkeyAction.zoom, f10)
              .having(const WhisperHotkey('w'), const Hotkey(HoldKey.f8)),
        );
        time.flushMicrotasks();
        expect(held.watching, isNull);
        calls.streaming.state.value = const StreamState(
          phase: StreamPhase.live,
          channelId: 'here',
        );
        time.flushMicrotasks();
        expect(held.watching, {'zoom': HoldKey.f10});
        expect(watcher.watching, isNull);
        held
          ..say('zoom', HeldSign.down)
          ..say('zoom', HeldSign.up)
          ..say('whisper.w', HeldSign.down);
        expect(holds, [
          (HotkeyAction.zoom, HeldSign.down),
          (HotkeyAction.zoom, HeldSign.up),
        ]);
        join(time);
        expect(held.watching?.keys, {'zoom', 'whisper.w'});
        leave(time);
        expect(held.watching, {'zoom': HoldKey.f10});
        calls.streaming.state.value = const StreamState();
        time.flushMicrotasks();
        expect(held.watching, isNull);
      }, asksForAllAtOnce: asksForAll);
    });
  }

  test('a changed hotkey counts at once during a call', () {
    run((time) {
      join(time);
      hotkeys.change(muteOnly.having(HotkeyAction.leave, f10));
      time.flushMicrotasks();
      expect(watcher.watching, {'mute': ctrlM, 'leave': f10});
      expect(saved.single[HotkeyAction.leave], f10);
    });
  });

  test('tries a new hotkey at once, so that the desktop asks right away', () {
    run((time) {
      hotkeys.change(muteOnly.having(HotkeyAction.leave, f10));
      time.flushMicrotasks();
      expect(watcher.starts, hasLength(1));
      expect(watcher.watching, isNull, reason: 'there is no call');
      expect(hotkeys.resultOf(HotkeyAction.leave), isA<Watching>());
    });
  });

  test('does not ask for a hotkey that only works in Null9', () {
    run((time) {
      hotkeys.change(muteOnly.having(HotkeyAction.search, f10));
      time.flushMicrotasks();
      expect(watcher.starts, isEmpty);
    });
  });

  test('goes back to the old hotkey when the desktop refuses a new one', () {
    run((time) {
      watcher.results[f10.id] = const Refused();
      hotkeys.change(muteOnly.having(HotkeyAction.mute, f10));
      time.flushMicrotasks();
      expect(hotkeys.choices, muteOnly);
      expect(saved.last, muteOnly);
      expect(hotkeys.refused, (HotkeyAction.mute, f10));
      hotkeys.change(muteOnly.having(HotkeyAction.leave, ctrlM));
      expect(hotkeys.refused, isNull);
      time.flushMicrotasks();
    });
  });

  group('a hotkey of a counter', () {
    const more = CounterHotkey('d', CounterStep.more);
    final choices = muteOnly.having(more, f10);
    final id = more.id;

    test('is watched outside a call too, while someone is signed in', () {
      run(
        (time) {
          time.flushMicrotasks();
          expect(watcher.watching, isNull);
          hotkeys.isSignedIn = true;
          time.flushMicrotasks();
          expect(watcher.watching, {id: f10}, reason: 'the others need a call');
          watcher.press(id);
          time.flushMicrotasks();
          expect(pressed, [more]);
          join(time);
          expect(watcher.watching, {'mute': ctrlM, id: f10});
          leave(time);
          expect(watcher.watching, {id: f10});
          hotkeys.isSignedIn = false;
          time.flushMicrotasks();
          expect(watcher.watching, isNull);
        },
        choices: choices,
        asksForAllAtOnce: false,
      );
    });

    test('is watched again after the system lost it', () {
      run(
        (time) {
          hotkeys.isSignedIn = true;
          time.flushMicrotasks();
          watcher.lose();
          time.flushMicrotasks();
          expect(watcher.watching, {id: f10});
        },
        choices: choices,
        asksForAllAtOnce: false,
      );
    });

    test('is tried with all others when it is set, and then stays', () {
      run((time) {
        hotkeys.isSignedIn = true;
        time.flushMicrotasks();
        expect(watcher.starts, isEmpty);
        hotkeys.change(choices);
        time.flushMicrotasks();
        expect(watcher.starts.first, {'mute': ctrlM, id: f10});
        expect(watcher.watching, {id: f10});
        expect(hotkeys.resultOf(more), isA<Watching>());
      }, asksForAllAtOnce: false);
    });

    test('needs a call where the desktop gives all keys or none', () {
      run((time) {
        hotkeys.isSignedIn = true;
        time.flushMicrotasks();
        expect(watcher.watching, isNull);
        join(time);
        expect(watcher.watching, {'mute': ctrlM, id: f10});
        leave(time);
        expect(watcher.watching, isNull);
      }, choices: choices);
    });

    test('works by the window where the system does not watch it', () {
      const press = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.f10,
        logicalKey: LogicalKeyboardKey.f10,
        timeStamp: Duration.zero,
      );
      run((time) {
        expect(hotkeys.pressInWindow(press, {}), isFalse);
        hotkeys.isSignedIn = true;
        time.flushMicrotasks();
        expect(hotkeys.pressInWindow(press, {}), isTrue);
        time.flushMicrotasks();
        expect(pressed, [more]);
        join(time);
        expect(
          hotkeys.pressInWindow(press, {}),
          isFalse,
          reason: 'the system reports it as well',
        );
        leave(time);
        expect(hotkeys.pressInWindow(press, {}), isTrue);
        time.flushMicrotasks();
      }, choices: choices);
    });
  });

  group('a key to hold for a whisper', () {
    const raid = WhisperHotkey('raid');
    final choices = muteOnly.having(raid, const Hotkey(HoldKey.f9));

    test('is watched during a call, and says each change', () {
      run((time) {
        final heard = <(HotkeyUse, HeldSign)>[];
        hotkeys.holds.listen(heard.add);
        expect(held.watching, isNull);
        calls.join(access);
        time.flushMicrotasks();
        expect(held.watching, {raid.id: HoldKey.f9});
        expect(watcher.watching, {'mute': ctrlM});
        for (final sign in HeldSign.values) {
          held.say(raid.id, sign);
        }
        expect(heard, [for (final sign in HeldSign.values) (raid, sign)]);
        expect(pressed, isEmpty);
      }, choices: choices);
    });

    test('comes back after a restart, and nothing else can have it', () {
      final again = HotkeyChoices.fromJson(choices.toJson());
      expect(again, choices);
      expect(
        again.usersOf(
          const Hotkey(HoldKey.f9, ctrl: true),
          talkKey: null,
          besides: HotkeyAction.deafen,
        ),
        [raid],
      );
    });
  });

  group('the key for screenshots', () {
    final choices = muteOnly
        .having(HotkeyAction.screenshot, f10)
        .having(const WhisperHotkey('raid'), const Hotkey(HoldKey.f9));

    test('is watched without a call, and nothing else works then', () {
      run((time) {
        hotkeys.takesScreenshots = true;
        time.flushMicrotasks();
        expect(watcher.watching, {'mute': ctrlM, 'screenshot': f10});
        expect(held.watching, isNull);
        watcher
          ..press('screenshot')
          ..press('mute');
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.screenshot]);
      }, choices: choices);
    });

    test('leaves the other keys to other apps where the system allows it', () {
      const more = CounterHotkey('d', CounterStep.more);
      run(
        (time) {
          hotkeys.takesScreenshots = true;
          time.flushMicrotasks();
          expect(watcher.watching, {'screenshot': f10});
          hotkeys.isSignedIn = true;
          time.flushMicrotasks();
          expect(watcher.watching, {
            'screenshot': f10,
            more.id: const Hotkey(HoldKey.f11),
          });
          hotkeys.takesScreenshots = false;
          time.flushMicrotasks();
          expect(watcher.watching, {more.id: const Hotkey(HoldKey.f11)});
        },
        choices: choices.having(more, const Hotkey(HoldKey.f11)),
        asksForAllAtOnce: false,
      );
    });

    test('lets a counter work too where the desktop keeps its key anyway', () {
      const more = CounterHotkey('d', CounterStep.more);
      run((time) {
        hotkeys
          ..takesScreenshots = true
          ..isSignedIn = true;
        time.flushMicrotasks();
        watcher
          ..press(more.id)
          ..press('mute');
        time.flushMicrotasks();
        expect(pressed, [more]);
      }, choices: choices.having(more, const Hotkey(HoldKey.f11)));
    });

    test('goes on through a call and after it', () {
      run((time) {
        hotkeys.takesScreenshots = true;
        time.flushMicrotasks();
        join(time);
        expect(watcher.watching, {'mute': ctrlM, 'screenshot': f10});
        expect(held.watching, isNotNull);
        leave(time);
        expect(watcher.watching, {'mute': ctrlM, 'screenshot': f10});
        expect(held.watching, isNull);
        hotkeys.change(hotkeys.choices.having(HotkeyAction.screenshot, null));
        time.flushMicrotasks();
        expect(watcher.watching, isNull);
      }, choices: choices);
    });

    test('belongs to nobody while screenshots are switched off', () {
      run((time) {
        time.flushMicrotasks();
        expect(watcher.starts, isEmpty);
        expect(told.last.$2, isNot(contains('screenshot')));
        join(time);
        expect(watcher.watching, {'mute': ctrlM});
        leave(time);
        hotkeys.takesScreenshots = true;
        time.flushMicrotasks();
        expect(watcher.watching, isNotNull);
        expect(told.last.$2, contains('screenshot'));
        hotkeys.takesScreenshots = false;
        time.flushMicrotasks();
        expect(watcher.watching, isNull);
      }, choices: choices);
    });

    test('works in the window where the system can not watch it', () {
      run((time) {
        bool press() => hotkeys.pressInWindow(
          const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f10,
            logicalKey: LogicalKeyboardKey.f10,
            timeStamp: Duration.zero,
          ),
          {PhysicalKeyboardKey.f10},
        );
        expect(press(), isFalse, reason: 'it is switched off');
        watcher.results[f10.id] = const CannotWatch(
          CannotWatchReason.noShortcutService,
        );
        hotkeys.takesScreenshots = true;
        time.flushMicrotasks();
        expect(press(), isTrue);
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.screenshot]);
        watcher.results.clear();
        join(time);
        expect(press(), isFalse, reason: 'the system reports it too');
      }, choices: choices);
    });
  });

  test('starts again when the system stopped watching', () {
    run((time) {
      join(time);
      watcher.lose();
      time.flushMicrotasks();
      expect(watcher.watching, {'mute': ctrlM});
    });
  });

  test('tells the desktop about all keys before either starts', () {
    run(
      (time) {
        expect(told.last, (HoldKey.f9, 'mute'));
        voice.change(voice.settings.withMode(VoiceMode.voiceActivation));
        expect(told.last, (null, 'mute'));
        hotkeys.change(muteOnly.having(HotkeyAction.leave, f10));
        expect(told.last, (null, 'mute leave'));
        time.flushMicrotasks();
      },
      settings: const VoiceSettings(
        mode: VoiceMode.pushToTalk,
        talkKey: HoldKey.f9,
      ),
    );
  });

  test('sets off nothing while a key is being chosen, or just after', () {
    run((time) {
      join(time);
      final taken = <HotkeyUse>[];
      hotkeys.beginChoosing(taken.add);
      watcher.press('mute');
      expect(taken, [HotkeyAction.mute]);
      hotkeys.endChoosing();
      watcher.press('mute');
      time.flushMicrotasks();
      expect(pressed, isEmpty, reason: 'the chosen key is still held');
      time.elapse(Hotkeys.afterChoosing);
      watcher.press('mute');
      time.flushMicrotasks();
      expect(pressed, [HotkeyAction.mute]);
    });
  });

  group('in the window', () {
    KeyDownEvent down(PhysicalKeyboardKey key) => KeyDownEvent(
      physicalKey: key,
      logicalKey: LogicalKeyboardKey.keyA,
      timeStamp: Duration.zero,
    );

    bool press(PhysicalKeyboardKey key, [Set<PhysicalKeyboardKey>? held]) =>
        hotkeys.pressInWindow(down(key), {...?held, key});

    test('takes the keys that only work in Null9', () {
      run((time) {
        expect(
          press(PhysicalKeyboardKey.keyK, {PhysicalKeyboardKey.controlRight}),
          isTrue,
        );
        expect(press(PhysicalKeyboardKey.keyK), isFalse);
        expect(
          press(PhysicalKeyboardKey.keyK, {
            PhysicalKeyboardKey.controlLeft,
            PhysicalKeyboardKey.altRight,
          }),
          isFalse,
        );
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.search]);
      });
    });

    test('a key held down is one press', () {
      run((time) {
        final repeated = hotkeys.pressInWindow(
          const KeyRepeatEvent(
            physicalKey: PhysicalKeyboardKey.keyK,
            logicalKey: LogicalKeyboardKey.keyK,
            timeStamp: Duration.zero,
          ),
          {PhysicalKeyboardKey.controlLeft, PhysicalKeyboardKey.keyK},
        );
        expect(repeated, isFalse);
      });
    });

    test('leaves the call keys to the system, so that none counts twice', () {
      run((time) {
        join(time);
        press(PhysicalKeyboardKey.keyM, {PhysicalKeyboardKey.controlLeft});
        time.flushMicrotasks();
        expect(pressed, isEmpty);
      });
    });

    test('takes the call keys where the system can not', () {
      run((time) {
        watcher.results[ctrlM.id] = const CannotWatch(
          CannotWatchReason.noShortcutService,
        );
        final held = {PhysicalKeyboardKey.controlLeft};
        expect(press(PhysicalKeyboardKey.keyM, held), isFalse);
        join(time);
        expect(press(PhysicalKeyboardKey.keyM, held), isTrue);
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.mute]);
      });
    });

    test('leaves the other keys to a terminal, but not those of the call', () {
      run((time) {
        watcher.results[ctrlM.id] = const CannotWatch(
          CannotWatchReason.noShortcutService,
        );
        join(time);
        bool pressInTerminal(PhysicalKeyboardKey key) => hotkeys.pressInWindow(
          down(key),
          {PhysicalKeyboardKey.controlLeft, key},
          onlyInCall: true,
        );
        expect(pressInTerminal(PhysicalKeyboardKey.keyK), isFalse);
        expect(pressInTerminal(PhysicalKeyboardKey.keyM), isTrue);
        time.flushMicrotasks();
        expect(pressed, [HotkeyAction.mute]);
      });
    });

    test('sets off nothing while a key is being chosen', () {
      run((time) {
        hotkeys.beginChoosing((_) {});
        press(PhysicalKeyboardKey.keyK, {PhysicalKeyboardKey.controlLeft});
        time.flushMicrotasks();
        expect(pressed, isEmpty);
        hotkeys.endChoosing();
      });
    });
  });
}
