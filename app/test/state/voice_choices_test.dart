import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/voice_choices.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_settings_store.dart';

void main() {
  test('come back after the app was closed', () async {
    final store = FakeSettingsStore();
    saveVoiceChoices(
      Settings(store),
      const VoiceSettings(
        microphoneId: 'm2',
        mode: VoiceMode.pushToTalk,
        talkKey: HoldKey.f9,
        noise: NoiseSuppression.off,
      ),
    );
    await pumpEventQueue();
    final settings = Settings(store);
    await settings.load();
    final choices = loadVoiceChoices(settings);
    expect(choices.microphoneId, 'm2');
    expect(choices.mode, VoiceMode.pushToTalk);
    expect(choices.talkKey, HoldKey.f9);
    expect(choices.noise, NoiseSuppression.off);
  });

  for (final damaged in ['{', '[]', '7', '']) {
    test('start over when they are damaged: "$damaged"', () {
      final settings = Settings(FakeSettingsStore())
        ..setChoice('voice', damaged);
      expect(loadVoiceChoices(settings).mode, VoiceMode.voiceActivation);
    });
  }
}
