import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/run_timer/open_run.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/run_timer.dart';
import 'package:null9/run_timer/saved_runs.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  group('the hotkeys', () {
    test('have no key at first', () {
      for (final use in RunHotkey.values) {
        expect(const HotkeyChoices()[use], isNull);
      }
    });

    test('are read back, and are watched while a game is in front', () {
      const key = Hotkey(HoldKey.f9);
      for (final use in RunHotkey.values) {
        final choices = const HotkeyChoices().having(use, key);
        expect(HotkeyChoices.fromJson(choices.toJson()), choices);
        expect(choices.duringCall, {use.id: key});
      }
    });

    test('another id is none of them', () {
      expect(HotkeyUse.fromId('run.'), isNull);
      expect(HotkeyUse.fromId('run.other'), isNull);
    });
  });

  group('the open run', () {
    late StreamController<HotkeyUse> presses;
    late Settings settings;
    late OpenRun open;
    late Duration now;
    final run = Run(id: 'a', name: 'Lantern Road', splits: const ['a', 'b']);

    setUp(() {
      presses = StreamController.broadcast(sync: true);
      settings = Settings(FakeSettingsStore());
      now = Duration.zero;
      open = OpenRun(settings, presses: presses.stream, now: () => now);
      addTearDown(open.dispose);
    });

    test('hotkeys do nothing without one', () {
      RunHotkey.values.forEach(presses.add);
      expect(open.timer, isNull);
      expect(settings.runs, isEmpty);
    });

    test('hotkeys start, split, undo and stop', () {
      open.open(run);
      presses
        ..add(RunHotkey.split)
        ..add(RunHotkey.split);
      expect(open.timer!.times, hasLength(1));
      presses.add(RunHotkey.undo);
      expect(open.timer!.times, isEmpty);
      presses.add(RunHotkey.stop);
      expect(open.timer!.phase, RunPhase.stopped);
      presses.add(HotkeyAction.mute);
      expect(open.timer!.phase, RunPhase.stopped);
    });

    test('best times are on this device as soon as the run ends', () {
      open.open(run);
      presses.add(RunHotkey.split);
      now = const Duration(seconds: 3);
      presses.add(RunHotkey.split);
      now = const Duration(seconds: 5);
      presses.add(RunHotkey.split);
      expect(settings.runs.single.bests, const [
        Duration(seconds: 3),
        Duration(seconds: 5),
      ]);
    });

    test('tells when a timer opens and closes', () {
      var told = 0;
      open
        ..addListener(() => told++)
        ..open(run)
        ..close()
        ..close();
      expect(open.timer, isNull);
      expect(told, 2);
    });
  });
}
