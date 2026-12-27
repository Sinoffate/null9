import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tone_settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/sound_settings.dart';
import 'package:null9/voice_input/voice_settings.dart';

import 'fake_microphone.dart';

void main() {
  late FakeTest test;
  late VoiceSettings settings;

  Future<void> show(
    WidgetTester tester, {
    VoiceSettings initial = const VoiceSettings(),
    Stream<double>? callLevel,
    bool usesButton = false,
  }) async {
    test = FakeTest();
    settings = initial;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => SoundSettings(
                settings: settings,
                onChanged: (changed) => setState(() => settings = changed),
                microphones: () async => const [
                  AudioDevice(id: 'usb', name: 'USB microphone'),
                ],
                speakers: () async => const [],
                test: test,
                callLevel: callLevel,
                usesButton: usesButton,
                sounds: usesButton ? null : TonePlayer.forThisSystem(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  double level(WidgetTester tester) => tester
      .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
      .value!;

  testWidgets('the test shows the level until it is stopped', (tester) async {
    await show(tester, initial: const VoiceSettings(microphoneId: 'usb'));
    await tester.tap(find.text('Test my microphone'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(test.microphone?.id, 'usb');
    expect(level(tester), 0.4);
    expect(find.textContaining('Open: others'), findsOneWidget);
    await tester.tap(find.text('Stop the test'));
    await tester.pump();
    expect(test.isRunning, isFalse);
    expect(level(tester), 0);
  });

  testWidgets('the test uses the choice for background noise', (tester) async {
    await show(tester);
    await tester.tap(find.text('Test my microphone'));
    await tester.pump();
    expect(test.noise, NoiseSuppression.strong);
    await tester.tap(find.text('Keep'));
    await tester.pump();
    expect(settings.noise, NoiseSuppression.off);
    expect(test.isRunning, isFalse);
    await tester.tap(find.text('Test my microphone'));
    await tester.pump();
    expect(test.noise, NoiseSuppression.off);
  });

  testWidgets('leaving the page stops the test', (tester) async {
    await show(tester);
    await tester.tap(find.text('Test my microphone'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(test.isRunning, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(test.isRunning, isFalse);
  });

  testWidgets('says when the test can not start', (tester) async {
    await show(tester);
    test.fails = true;
    await tester.tap(find.text('Test my microphone'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Could not test the microphone.'), findsOneWidget);
    expect(find.text('Test my microphone'), findsOneWidget);
  });

  testWidgets('a call shows its own level and offers no test', (tester) async {
    final call = StreamController<double>();
    addTearDown(call.close);
    await show(tester, callLevel: call.stream);
    expect(find.text('Test my microphone'), findsNothing);
    call.add(0.7);
    await tester.pump();
    await tester.pump();
    expect(level(tester), 0.7);
  });

  testWidgets('choosing a key hides the level to open at', (tester) async {
    await show(tester);
    // Four of them are for the sounds.
    expect(find.byType(Slider), findsNWidgets(5));
    expect(find.textContaining('while you are muted'), findsOneWidget);
    await tester.ensureVisible(find.text('While I hold a key'));
    await tester.tap(find.text('While I hold a key'));
    await tester.pump();
    expect(settings.mode, VoiceMode.pushToTalk);
    expect(find.byType(Slider), findsNWidgets(4));
    expect(find.textContaining('while you are muted'), findsNothing);
  });

  testWidgets('an unplugged microphone is shown as such', (tester) async {
    await show(tester, initial: const VoiceSettings(microphoneId: 'gone'));
    expect(find.text('Not connected now'), findsWidgets);
    expect(settings.microphoneId, 'gone');
  });

  testWidgets('the sounds can be turned off', (tester) async {
    await show(tester);
    const name = 'Play a sound when I mute or deafen';
    expect(find.byType(ToneSettings), findsOneWidget);
    await tester.ensureVisible(find.text(name));
    await tester.tap(find.text(name));
    await tester.pump();
    expect(settings.sounds, isFalse);
    expect(find.byType(ToneSettings), findsNothing);
    expect(VoiceSettings.fromJson(settings.toJson()).sounds, isFalse);
  });

  testWidgets('a phone offers a button to hold, not a key', (tester) async {
    await show(tester, usesButton: true);
    expect(find.text('While I hold a key'), findsNothing);
    await tester.tap(find.text('While I hold a button'));
    await tester.pump();
    expect(settings.mode, VoiceMode.pushToTalk);
  });
}
