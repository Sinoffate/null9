import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/headset/headset_choice.dart';
import 'package:null9/screens/settings_view.dart';

import '../permissions/open_app.dart';
import 'fake_headset.dart';

/// The button on a headset, with the app's real screens.
void main() {
  late OpenApp app;
  late FakeHeadset system;
  late List<bool> hadAction;

  Future<void> open(
    WidgetTester tester, {
    ServerDetails? server,
    HeadsetUse use = HeadsetUse.mute,
  }) async {
    app = OpenApp();
    if (server != null) app.api.serverList = [server];
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
    HeadsetChoice(use: use).save(app.settings);
    system = FakeHeadset();
    hadAction = [];
    final headset = app.headset = HeadsetButtons(
      calls: app.calls,
      system: system,
      settings: app.settings,
      withSign: (action) async {
        hadAction.add(action != null);
        await action?.call();
      },
    );
    addTearDown(headset.dispose);
    await app.open(tester);
  }

  CallState state() => app.calls.state.value;

  Future<void> press(WidgetTester tester) async {
    await system.press();
    await tester.pumpAndSettle(HeadsetButtons.oncePer * 2);
  }

  testDesktop('it mutes and unmutes as the button on the screen does', (
    tester,
  ) async {
    await open(tester);
    app.calls.state.value = const CallState(phase: CallPhase.inCall);
    await press(tester);
    expect(state().isMuted, isTrue);
    await press(tester);
    expect(state().isMuted, isFalse);
  });

  testDesktop('nobody unmutes past a moderator', (tester) async {
    await open(tester);
    app.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      isMuted: true,
      maySpeak: false,
    );
    await press(tester);
    expect(state().isMuted, isTrue);
    expect(hadAction, [false]);
  });

  testDesktop('nor when the server says they are muted in the channel', (
    tester,
  ) async {
    await open(
      tester,
      server: serverWith().withChannels(const [
        Channel(
          id: 'room',
          name: 'Staff room',
          kind: ChannelKind.voice,
          permissions: all,
          isMutedHere: true,
        ),
      ]),
    );
    await app.session.joinCall(app.session.server!.channels.single);
    await tester.pumpAndSettle();
    await press(tester);
    expect(state().isMuted, isTrue);
    expect(hadAction, [false]);
  });

  testDesktop('it leaves the call', (tester) async {
    await open(tester, use: HeadsetUse.leave);
    app.calls.state.value = const CallState(phase: CallPhase.inCall);
    await press(tester);
    expect(app.calls.leaveCount, 1);
  });

  testDesktop('its settings are there only with what comes later', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text(soundPage.title).first);
    expect(find.text('Button on your headset'), findsOneWidget);
    app.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(find.text('Button on your headset'), findsNothing);
  });
}
