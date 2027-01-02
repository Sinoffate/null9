import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/headset/headset_choice.dart';
import 'package:null9/screens/voice_pages.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import 'fake_headset.dart';

void main() {
  late FakeHeadset system;
  late HeadsetButtons buttons;
  var hotkeysOpened = 0;

  Future<void> show(
    WidgetTester tester, {
    bool isPhone = false,
    bool isThere = true,
  }) async {
    final calls = FakeCallService();
    final voice = voiceFor(calls);
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    system = FakeHeadset(playIsInstead: isPhone);
    buttons = HeadsetButtons(
      calls: calls,
      system: system,
      settings: settings,
      withSign: (action) async => action?.call(),
    );
    hotkeysOpened = 0;
    addTearDown(() {
      buttons.dispose();
      voice.dispose();
    });
    tester.view.physicalSize = const Size(800, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: VoiceScope(
            voice: voice,
            headset: isThere ? buttons : null,
            onHotkeys: isPhone ? null : () => hotkeysOpened++,
            child: SoundPage(settings: settings),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
  }

  testWidgets('it is not there where Null9 can not ask for the button', (
    tester,
  ) async {
    await show(tester, isThere: false);
    expect(find.text('Button on your headset'), findsNothing);
  });

  testWidgets('nothing is chosen at first, and the play button stays off', (
    tester,
  ) async {
    await show(tester);
    expect(buttons.choice, const HeadsetChoice());
    expect(find.text('Use the play button too'), findsNothing);
    await tap(tester, 'Mute and unmute');
    expect(buttons.choice, const HeadsetChoice(use: HeadsetUse.mute));
    expect(find.textContaining('You always hear a sound'), findsOneWidget);
    await tap(tester, 'Use the play button too');
    expect(buttons.choice.usesPlay, isTrue);
  });

  testWidgets('the play button can be turned on from what was tried', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, 'Leave the call');
    await tap(tester, 'Try the button');
    expect(find.textContaining('Null9 waits 10 seconds'), findsOneWidget);
    await system.press(isPlay: true);
    await tester.pump();
    await tap(tester, 'Use it');
    expect(
      buttons.choice,
      const HeadsetChoice(use: HeadsetUse.leave, usesPlay: true),
    );
    expect(find.text('Try the button'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('it says what the call button does', (tester) async {
    await show(tester);
    await tap(tester, 'Mute and unmute');
    await tap(tester, 'Try the button');
    await system.press();
    await tester.pump();
    expect(
      find.text(
        'Your headset sent the call button. In a call it mutes and unmutes '
        'you.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'Done');
    expect(find.text('That works'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('when nothing arrives, a hotkey is offered on a computer', (
    tester,
  ) async {
    await show(tester);
    await tap(tester, 'Try the button');
    await tester.pump(const Duration(seconds: 11));
    expect(find.text('Nothing arrived'), findsOneWidget);
    await tap(tester, 'Set a hotkey');
    expect(hotkeysOpened, 1);
    await tap(tester, 'Try again');
    await tap(tester, 'Stop');
    expect(find.text('Try the button'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a phone uses the play button instead, and has no hotkeys', (
    tester,
  ) async {
    await show(tester, isPhone: true);
    await tap(tester, 'Mute and unmute');
    expect(find.text('Use the play button instead'), findsOneWidget);
    await tap(tester, 'Try the button');
    expect(
      find.text('Waiting for the call button. 30 seconds left.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 16));
    expect(
      find.text('Waiting for the play button. 14 seconds left.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Nothing arrived'), findsOneWidget);
    expect(find.text('Set a hotkey'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });
}
