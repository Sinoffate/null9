import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/state/saved_hotkeys.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  late Settings settings;
  setUp(() => settings = Settings(FakeSettingsStore()));

  test('a new app starts with its own hotkeys', () {
    expect(loadHotkeys(settings), const HotkeyChoices());
  });

  test('changed and cleared hotkeys are kept', () {
    final choices = const HotkeyChoices()
        .having(HotkeyAction.mute, const Hotkey(HoldKey.m, ctrl: true))
        .having(HotkeyAction.search, null);
    saveHotkeys(settings, choices);
    expect(loadHotkeys(settings), choices);
  });

  for (final damaged in ['{"mute":', '[]', 'null', '3']) {
    test('a damaged choice, $damaged, sets no hotkey', () {
      settings.setChoice('hotkeys', damaged);
      final choices = loadHotkeys(settings);
      for (final action in HotkeyAction.values) {
        expect(choices[action], isNull);
      }
    });
  }

  test('neither does one of another type', () {
    settings.setChoice('hotkeys', true);
    expect(loadHotkeys(settings)[HotkeyAction.search], isNull);
  });
}
