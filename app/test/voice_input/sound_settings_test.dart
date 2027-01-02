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

const usb = AudioDevice(id: 'usb', name: 'USB microphone');
const desk = AudioDevice(id: 'desk', name: 'Desk microphone');
const headphones = AudioDevice(id: 'phones', name: 'Headphones');

void main() {
  late FakeTest test;
  late VoiceSettings settings;
  late List<AudioDevice> microphones;
  late List<AudioDevice> speakers;

  Future<void> show(
    WidgetTester tester, {
    VoiceSettings initial = const VoiceSettings(),
    Stream<double>? callLevel,
    bool usesButton = false,
    bool countsByKey = false,
  }) async {
    test = FakeTest();
    settings = initial;
    microphones = const [usb];
    speakers = const [];
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => SoundSettings(
                settings: settings,
                onChanged: (changed) => setState(() => settings = changed),
                microphones: () async => microphones,
                speakers: () async => speakers,
                canSplitSpeakers: !usesButton,
                test: test,
                callLevel: callLevel,
                usesButton: usesButton,
                countsByKey: countsByKey,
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

  testWidgets('even voices start off and microphone alerts on', (tester) async {
    await show(tester);
    for (final (name, isOn) in [
      ('Even out voices', false),
      ('Tell me about trouble with my microphone', true),
    ]) {
      final row = find.widgetWithText(SwitchListTile, name);
      expect(tester.widget<SwitchListTile>(row).value, isOn);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(row).value, !isOn);
    }
    expect((settings.evenVoices, settings.microphoneAlerts), (true, false));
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
    // Nine of them are for the sounds.
    expect(find.byType(Slider), findsNWidgets(10));
    expect(find.textContaining('also while you are muted'), findsOneWidget);
    await tester.ensureVisible(find.text('While I hold a key'));
    await tester.tap(find.text('While I hold a key'));
    await tester.pump();
    expect(settings.mode, VoiceMode.pushToTalk);
    expect(find.byType(Slider), findsNWidgets(9));
    expect(find.textContaining('also while you are muted'), findsNothing);
  });

  testWidgets('an unplugged microphone is shown as such', (tester) async {
    await show(tester, initial: const VoiceSettings(microphoneId: 'gone'));
    expect(find.text('Not connected now'), findsWidgets);
    expect(settings.microphoneId, 'gone');
  });

  group('while the page is open', () {
    Future<void> look(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
    }

    Finder menu(String label) =>
        find.widgetWithText(DropdownMenu<String?>, label).first;

    testWidgets('plugged in devices appear', (tester) async {
      await show(tester);
      microphones = const [usb, desk];
      speakers = const [headphones];
      await look(tester);
      for (final (label, name) in [
        ('Microphone', 'Desk microphone'),
        ('Speaker', 'Headphones'),
      ]) {
        await tester.tap(menu(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }
      expect(settings.microphoneId, 'desk');
      expect(settings.speakerId, 'phones');
      expect(settings.soundsSpeakerId, isNull);
    });

    testWidgets('each kind of sound can have its own speaker', (tester) async {
      tester.view.physicalSize = const Size(2400, 4800);
      addTearDown(tester.view.reset);
      await show(tester);
      speakers = const [headphones];
      await look(tester);
      for (final label in [
        'Streams and the soundboard',
        "Null9's own sounds",
      ]) {
        await tester.tap(menu(label));
        await tester.pumpAndSettle();
        expect(find.text('The same as the call'), findsWidgets);
        await tester.tap(find.text('Headphones').last);
        await tester.pumpAndSettle();
      }
      expect(settings.streamsSpeakerId, 'phones');
      expect(settings.soundsSpeakerId, 'phones');
      expect(settings.speakerId, isNull);
    });

    testWidgets('a phone has no other speaker to offer', (tester) async {
      await show(tester, usesButton: true);
      expect(find.text("Null9's own sounds"), findsNothing);
    });

    testWidgets('what the system uses on Linux is listed once', (tester) async {
      await show(tester);
      microphones = const [
        AudioDevice(id: 'default: Desk', name: 'default: Desk'),
        AudioDevice(id: 'Desk', name: 'Desk'),
      ];
      await look(tester);
      await tester.tap(menu('Microphone'));
      await tester.pumpAndSettle();
      expect(find.text('default: Desk'), findsNothing);
      expect(find.text('Desk'), findsWidgets);
    });

    testWidgets('an open menu follows too', (tester) async {
      await show(tester);
      await tester.tap(menu('Microphone'));
      await tester.pumpAndSettle();
      expect(find.text('Desk microphone').hitTestable(), findsNothing);
      microphones = const [usb, desk];
      await look(tester);
      await tester.pumpAndSettle();
      expect(find.text('Desk microphone').hitTestable(), findsOneWidget);
    });

    testWidgets('the chosen one can go and come back', (tester) async {
      await show(tester, initial: const VoiceSettings(microphoneId: 'usb'));
      String shown() => tester
          .widget<TextField>(
            find.descendant(
              of: menu('Microphone'),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text;
      expect(shown(), 'USB microphone');
      microphones = const [desk];
      await look(tester);
      expect(shown(), 'Not connected now');
      microphones = const [desk, usb];
      await look(tester);
      expect(shown(), 'USB microphone');
      expect(settings.microphoneId, 'usb');
    });

    for (final id in ['usb', null]) {
      testWidgets('unplugging the microphone ends the test, with $id chosen', (
        tester,
      ) async {
        await show(tester, initial: VoiceSettings(microphoneId: id));
        microphones = const [usb, desk];
        await look(tester);
        await tester.tap(find.text('Test my microphone'));
        await tester.pump();
        expect(test.isRunning, isTrue);
        microphones = const [desk];
        await look(tester);
        expect(test.isRunning, isFalse);
        expect(
          find.text('USB microphone was unplugged, so the test stopped.'),
          findsOneWidget,
        );
      });
    }

    testWidgets('another device leaves the test alone', (tester) async {
      await show(tester);
      microphones = const [usb, desk];
      await look(tester);
      await tester.tap(find.text('Test my microphone'));
      microphones = const [usb];
      await look(tester);
      expect(test.isRunning, isTrue);
    });
  });

  testWidgets('the test never opens a microphone nobody chose', (tester) async {
    await show(tester, initial: const VoiceSettings(microphoneId: 'gone'));
    await tester.tap(find.text('Test my microphone'));
    await tester.pump();
    expect(test.isRunning, isFalse);
    expect(
      find.text('Your microphone is not connected. Choose another one.'),
      findsOneWidget,
    );
  });

  testWidgets('the sounds can be turned off', (tester) async {
    await show(tester);
    const name = 'Play a sound when I mute or deafen';
    expect(find.byType(ToneSettings), findsNWidgets(2));
    await tester.ensureVisible(find.text(name));
    await tester.tap(find.text(name));
    await tester.pump();
    expect(settings.sounds, isFalse);
    // Those for joining stay.
    expect(find.byType(ToneSettings), findsOneWidget);
    expect(find.text('Someone joins'), findsOneWidget);
    expect(VoiceSettings.fromJson(settings.toJson()).sounds, isFalse);
  });

  testWidgets('has no words about timers where there are none', (tester) async {
    await show(tester);
    expect(find.textContaining('timer'), findsNothing);
  });

  testWidgets('the sounds of counting by hotkey are there with the hotkeys', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Sounds for counters'), findsNothing);
    await show(tester, countsByKey: true);
    expect(find.text('Sounds for counters'), findsOneWidget);
    expect(find.text('A hotkey did not count'), findsOneWidget);
  });

  testWidgets('a phone offers a button to hold, not a key', (tester) async {
    await show(tester, usesButton: true);
    expect(find.text('While I hold a key'), findsNothing);
    await tester.tap(find.text('While I hold a button'));
    await tester.pump();
    expect(settings.mode, VoiceMode.pushToTalk);
  });
}
