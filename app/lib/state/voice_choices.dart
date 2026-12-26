import 'dart:convert';

import '../voice_input/voice_settings.dart';
import 'settings.dart';

const _name = 'voice';

/// The microphone choices kept in [settings], or those of a new app.
VoiceSettings loadVoiceChoices(Settings settings) {
  try {
    final saved = jsonDecode(settings.choice<String>(_name) ?? '{}');
    if (saved is Map<String, Object?>) return VoiceSettings.fromJson(saved);
  } on FormatException {
    // Someone changed the file by hand.
  }
  return const VoiceSettings();
}

void saveVoiceChoices(Settings settings, VoiceSettings choices) =>
    settings.setChoice(_name, jsonEncode(choices.toJson()));
