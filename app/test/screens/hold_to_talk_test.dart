import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/screens/hold_to_talk.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/voice_gate.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';

void main() {
  late FakeCallService calls;
  late VoiceInput voice;
  late ValueNotifier<String?> refusal;
  late ValueNotifier<bool> isShown;

  Future<void> open(
    WidgetTester tester, {
    bool pressesOnce = false,
    bool hasScreenReader = false,
  }) async {
    calls = FakeCallService();
    refusal = ValueNotifier(null);
    isShown = ValueNotifier(true);
    voice = voiceFor(
      calls,
      settings: VoiceSettings(
        mode: VoiceMode.pushToTalk,
        pressesOnce: pressesOnce,
      ),
    );
    addTearDown(voice.dispose);
    await voice.join(
      CallAccess.parse(
        server: 'ws://127.0.0.1:7880',
        token: 'a.b.c',
        testKey: 'a key for this test',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(accessibleNavigation: hasScreenReader),
          child: child!,
        ),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([calls.state, refusal, isShown]),
            builder: (_, _) => isShown.value
                ? Column(
                    children: [
                      TalkButton(
                        voice: voice,
                        state: calls.state.value,
                        refusal: refusal.value,
                      ),
                      TalkModeSwitch(voice: voice),
                    ],
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Whether others hear this person, once the end of a word had its time.
  Future<bool> isHeard(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(VoiceGate.keyTail);
    await tester.pump();
    return calls.state.value.isMicrophoneOpen;
  }

  Finder talk(String text) => find.text(text);
  Future<TestGesture> hold(WidgetTester tester) =>
      tester.startGesture(tester.getCenter(talk('Hold to talk')));

  testWidgets('is heard while a finger holds the button', (tester) async {
    await open(tester);
    expect(await isHeard(tester), isFalse);
    final finger = await hold(tester);
    expect(await isHeard(tester), isTrue);
    expect(find.text('Others hear you'), findsOneWidget);
    // A thumb can slide off without letting go.
    await finger.moveBy(const Offset(0, 400));
    expect(await isHeard(tester), isTrue);
    await finger.up();
    expect(await isHeard(tester), isFalse);
    expect(find.text('Hold to talk'), findsOneWidget);
  });

  testWidgets('another finger does not let go for the first', (tester) async {
    await open(tester);
    final first = await hold(tester);
    await tester.pump();
    final second = await tester.startGesture(
      tester.getCenter(talk('Others hear you')),
      pointer: 9,
    );
    await second.up();
    expect(await isHeard(tester), isTrue);
    await first.up();
    expect(await isHeard(tester), isFalse);
  });

  /// Every way to stop being heard without lifting the finger.
  final endings = <String, Future<void> Function(WidgetTester, TestGesture)>{
    'the system takes the touch': (_, finger) => finger.cancel(),
    'something opens over the call': (tester, _) async {
      final context = tester.element(find.byType(TalkButton));
      showDialog<void>(context: context, builder: (_) => const Text('Over'));
    },
    'the button goes away': (_, _) async => isShown.value = false,
    'the app goes to the back': (tester, _) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
    },
    'the call reconnects': (_, _) async => calls.state.value = CallState(
      phase: CallPhase.reconnecting,
      isMicrophoneOpen: calls.isMicrophoneOpen,
    ),
    'the call ends': (_, _) => calls.leave(),
    'the person mutes themselves': (_, _) => calls.setMuted(true),
    'a moderator mutes them': (_, _) async => refusal.value = 'Muted by Mako',
  };
  for (final MapEntry(key: what, value: end) in endings.entries) {
    testWidgets('closes when $what', (tester) async {
      await open(tester);
      final finger = await hold(tester);
      expect(await isHeard(tester), isTrue);
      await end(tester, finger);
      // At once, because the system can stop the app before any time has passed.
      await tester.pump();
      expect(calls.isMicrophoneOpen, isFalse);
    });
  }

  testWidgets('closes when the app goes to the back right after the finger '
      'lifts', (tester) async {
    await open(tester);
    final finger = await hold(tester);
    expect(await isHeard(tester), isTrue);
    await finger.up();
    expect(calls.isMicrophoneOpen, isTrue);
    await endings['the app goes to the back']!(tester, finger);
    await tester.pump();
    expect(calls.isMicrophoneOpen, isFalse);
  });

  testWidgets('a finger from before does not open it later', (tester) async {
    await open(tester);
    await calls.setMuted(true);
    await tester.pump();
    final finger = await tester.startGesture(
      tester.getCenter(talk('You are muted')),
    );
    await calls.setMuted(false);
    await tester.pump();
    await finger.moveBy(const Offset(4, 0));
    expect(await isHeard(tester), isFalse);
    await finger.up();
    final again = await hold(tester);
    expect(await isHeard(tester), isTrue);
    await again.up();
    await isHeard(tester);
  });

  testWidgets('says why talking is not possible', (tester) async {
    await open(tester);
    refusal.value = 'Muted by Mako';
    await tester.pump();
    await tester.tap(talk('Muted by Mako'));
    expect(await isHeard(tester), isFalse);
  });

  testWidgets('one press opens it and the next closes it', (tester) async {
    await open(tester, pressesOnce: true);
    await tester.tap(talk('Press to talk'));
    expect(await isHeard(tester), isTrue);
    await tester.tap(talk('Microphone open. Press to stop'));
    expect(await isHeard(tester), isFalse);
    // It must not stay open unnoticed either.
    await tester.tap(talk('Press to talk'));
    expect(await isHeard(tester), isTrue);
    isShown.value = false;
    expect(await isHeard(tester), isFalse);
  });

  testWidgets('a screen reader presses it once', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, hasScreenReader: true);
    expect(find.text('Press to talk'), findsOneWidget);
    final button = find.semantics.byLabel('Talk');
    tester.semantics.tap(button);
    expect(await isHeard(tester), isTrue);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Talk')),
      isSemantics(isButton: true, isToggled: true, hasTapAction: true),
    );
    tester.semantics.tap(button);
    expect(await isHeard(tester), isFalse);
    semantics.dispose();
  });

  testWidgets('a finger takes over from a tool that pressed the button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // Switch Access presses it without the app knowing that it is there.
    await open(tester);
    tester.semantics.tap(find.semantics.byLabel('Talk'));
    expect(await isHeard(tester), isTrue);
    expect(find.text('Microphone open. Press to stop'), findsOneWidget);
    final finger = await tester.startGesture(
      tester.getCenter(talk('Microphone open. Press to stop')),
    );
    expect(await isHeard(tester), isTrue);
    await finger.up();
    expect(await isHeard(tester), isFalse);
    expect(find.text('Hold to talk'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('changes between the button and speaking up', (tester) async {
    await open(tester);
    await tester.tap(find.text('Open my microphone when I speak'));
    await tester.pump();
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    expect(find.text('Hold to talk'), findsNothing);
    await tester.tap(find.text('Hold a button to talk'));
    await tester.pump();
    expect(voice.settings.mode, VoiceMode.pushToTalk);
    expect(await isHeard(tester), isFalse);
  });
}
