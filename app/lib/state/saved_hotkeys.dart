import 'dart:convert';

import '../hotkeys/hotkey_choices.dart';
import 'settings.dart';

const _name = 'hotkeys';

/// The hotkeys kept in [settings], or those of a new app.
HotkeyChoices loadHotkeys(Settings settings) {
  final kept = settings.choice<Object>(_name);
  if (kept == null) return const HotkeyChoices();
  try {
    if (kept is String) {
      final saved = jsonDecode(kept);
      if (saved is Map<String, Object?>) return HotkeyChoices.fromJson(saved);
    }
  } on FormatException {
    // Someone changed the file by hand.
  }
  // Not those of a new app either: nobody chose them here.
  return const HotkeyChoices.none();
}

void saveHotkeys(Settings settings, HotkeyChoices choices) =>
    settings.setChoice(_name, jsonEncode(choices.toJson()));
