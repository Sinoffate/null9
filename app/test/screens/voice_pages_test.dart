import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/voice_pages.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(body: child),
    ),
  );

  testWidgets('how much noise to remove is saved, and reaches the calls', (
    tester,
  ) async {
    final calls = FakeCallService();
    VoiceSettings? saved;
    final voice = voiceFor(calls, save: (settings) => saved = settings);
    addTearDown(voice.dispose);
    await show(
      tester,
      VoiceScope(
        voice: voice,
        child: SoundPage(settings: Settings(FakeSettingsStore())),
      ),
    );
    expect(calls.noiseSuppression, NoiseSuppression.strong);
    await tester.tap(find.text('Remove some'));
    await tester.pump();
    expect(saved!.noise, NoiseSuppression.builtIn);
    expect(calls.noiseSuppression, NoiseSuppression.builtIn);
    calls.state.value = const CallState(phase: CallPhase.joining);
    await tester.pump();
    expect(find.text('Test my microphone'), findsNothing);
  });

  testWidgets('says that a music channel keeps the noise', (tester) async {
    final calls = FakeCallService();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    final voice = voiceFor(calls);
    addTearDown(voice.dispose);
    await show(
      tester,
      VoiceScope(
        voice: voice,
        child: SoundPage(settings: Settings(FakeSettingsStore())),
      ),
    );
    expect(find.textContaining('Off in this call'), findsNothing);
    await calls.setSound(const VoiceSound(mode: SoundMode.music));
    await tester.pump();
    expect(find.textContaining('Off in this call'), findsOneWidget);
  });

  testWidgets('says that night voice removes less noise', (tester) async {
    final calls = FakeCallService();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    final voice = voiceFor(calls);
    addTearDown(voice.dispose);
    await show(
      tester,
      VoiceScope(
        voice: voice,
        child: SoundPage(settings: Settings(FakeSettingsStore())),
      ),
    );
    Set<NoiseSuppression> chosen() => tester
        .widget<SegmentedButton<NoiseSuppression>>(
          find.byType(SegmentedButton<NoiseSuppression>),
        )
        .selected;
    expect(chosen(), {NoiseSuppression.strong});
    calls.nightVoice.turnOn();
    await tester.pump();
    expect(chosen(), {NoiseSuppression.builtIn});
    expect(find.textContaining('while night voice is on'), findsOneWidget);
    expect(voice.settings.noise, NoiseSuppression.strong);

    await tester.tap(find.text('Keep'));
    await tester.pump();
    expect(chosen(), {NoiseSuppression.off});
    expect(find.textContaining('while night voice is on'), findsNothing);
    calls.nightVoice.turnOff();
    await tester.pump();
    expect(chosen(), {NoiseSuppression.off});
  });

  testWidgets('the call bar names the button where there are no keys', (
    tester,
  ) async {
    final voice = voiceFor(
      FakeCallService(),
      settings: const VoiceSettings(
        mode: VoiceMode.pushToTalk,
        talkKey: HoldKey.f9,
      ),
    );
    addTearDown(voice.dispose);
    await show(
      tester,
      MicrophoneSign(
        voice: voice,
        state: const CallState(phase: CallPhase.inCall),
      ),
    );
    expect(find.text('Hold to talk'), findsOneWidget);
  });
}
