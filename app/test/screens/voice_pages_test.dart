import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/voice_pages.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(body: child),
    ),
  );

  testWidgets('a talk key is chosen, tried and saved', (tester) async {
    final watcher = FakeWatcher();
    VoiceSettings? saved;
    final voice = voiceFor(
      FakeCallService(),
      watcher: watcher,
      save: (settings) => saved = settings,
    );
    addTearDown(voice.dispose);
    await show(
      tester,
      VoiceScope(
        voice: voice,
        child: const ShortcutsPage(system: KeySystem.x11),
      ),
    );
    await tester.tap(find.text('Choose a key'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    await tester.pumpAndSettle();
    expect(find.text('Hold to talk: F9'), findsOneWidget);
    expect(saved!.talkKey, HoldKey.f9);
    expect(watcher.starts, 1);
    expect(watcher.watching, isNull);
  });

  testWidgets('how much noise to remove is saved, and reaches the calls', (
    tester,
  ) async {
    final calls = FakeCallService();
    VoiceSettings? saved;
    final voice = voiceFor(calls, save: (settings) => saved = settings);
    addTearDown(voice.dispose);
    await show(tester, VoiceScope(voice: voice, child: const SoundPage()));
    expect(calls.noiseSuppression, NoiseSuppression.strong);
    await tester.tap(find.text('Remove some'));
    await tester.pump();
    expect(saved!.noise, NoiseSuppression.builtIn);
    expect(calls.noiseSuppression, NoiseSuppression.builtIn);
    calls.state.value = const CallState(phase: CallPhase.joining);
    await tester.pump();
    expect(find.text('Test my microphone'), findsNothing);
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
