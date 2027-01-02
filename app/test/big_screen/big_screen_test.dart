import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/big_screen/big_screen.dart';
import 'package:null9/big_screen/big_side.dart';
import 'package:null9/big_screen/big_start.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/big_screen/pick.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/voice_gate.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart';
import 'couch.dart';

const _code =
    '10000 20000 30000 40000 50000 60000 70000 80000 90000 11000 12000 13000';

void main() {
  late Couch couch;
  setUp(() => couch = Couch());

  group('Gamepads are read', () {
    testDesktop('only while Null9 is in front', (tester) async {
      await couch.open(tester);
      await couch.join(tester, 'Workshop');
      final pads = couch.pads;
      expect(pads.isOpen, isTrue);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        expect(pads.isOpen, isFalse, reason: '$state');
        await couch.press(tester, PadButton.mute);
        expect(couch.it.calls.state.value.isMuted, isFalse, reason: '$state');
        // The system never goes from one of these straight to another in every case.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(pads.isOpen, isTrue);
      }
      await couch.press(tester, PadButton.mute);
      expect(couch.it.calls.state.value.isMuted, isTrue);
    });

    testDesktop('not in the normal view, and never for anyone else', (
      tester,
    ) async {
      couch.it.settings.interface = null;
      await couch.open(tester);
      expect(couch.pads.opened, 0);
      couch.it.settings.interface = BigScreen.id;
      await tester.pumpAndSettle();
      expect(couch.pads.isOpen, isTrue);
      couch.it.settings.interface = null;
      await tester.pumpAndSettle();
      expect(couch.pads.isOpen, isFalse);
    });

    testDesktop('not before anyone knows whether Null9 is in front', (
      tester,
    ) async {
      expect(tester.binding.lifecycleState, isNull);
      await couch.it.open(tester, size: const Size(1280, 720));
      expect(couch.pads.opened, 0);
      Couch.inFront(tester);
      expect(couch.pads.isOpen, isTrue);
    });
  });

  group('Someone who holds a button to talk', () {
    Future<bool> isHeard(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(VoiceGate.keyTail);
      await tester.pump();
      return couch.it.calls.state.value.isMicrophoneOpen;
    }

    Future<void> start(WidgetTester tester) async {
      await couch.holdToTalk(tester);
      await couch.open(tester);
      await couch.join(tester, 'Workshop');
      expect(await isHeard(tester), isFalse);
      couch.pads.hold(PadButton.mute);
      expect(await isHeard(tester), isTrue);
    }

    testDesktop('is heard while they do', (tester) async {
      await start(tester);
      couch.pads.release(PadButton.mute);
      expect(await isHeard(tester), isFalse);
    });

    testDesktop('is not heard once the gamepad is gone', (tester) async {
      await start(tester);
      couch.pads.plugIn(null);
      expect(await isHeard(tester), isFalse);
      expect(
        find.textContaining('The gamepad is gone.', findRichText: true),
        findsOne,
      );
      await Couch.settle(tester);
    });

    testDesktop('is not heard once a game is in front', (tester) async {
      await start(tester);
      Couch.inFront(tester, isIt: false);
      expect(await isHeard(tester), isFalse);
      Couch.inFront(tester);
      expect(await isHeard(tester), isFalse);
    });

    testDesktop('can do it with the button in the panel too', (tester) async {
      await start(tester);
      couch.pads.release(PadButton.mute);
      await couch.go(tester, PadButton.right, 'More');
      await couch.go(tester, PadButton.down, 'Mute is off. Hold to talk');
      couch.pads.hold(PadButton.select);
      expect(await isHeard(tester), isTrue);
      couch.pads.release(PadButton.select);
      expect(await isHeard(tester), isFalse);
    });

    final talk = find.widgetWithText(BigControl, 'Hold to talk');

    Future<TestGesture> startWithMouse(WidgetTester tester) async {
      await couch.holdToTalk(tester);
      await couch.open(tester);
      await couch.join(tester, 'Workshop');
      final mouse = await tester.startGesture(
        tester.getCenter(talk),
        kind: PointerDeviceKind.mouse,
      );
      expect(await isHeard(tester), isTrue);
      return mouse;
    }

    testDesktop('is heard while they hold it with a mouse', (tester) async {
      final mouse = await startWithMouse(tester);
      await mouse.up();
      expect(await isHeard(tester), isFalse);
    });

    testDesktop('is not heard after a reconnect with nobody holding it', (
      tester,
    ) async {
      final mouse = await startWithMouse(tester);
      final ann = Couch.person('ann', 'Ann');
      couch.setPeople([ann], phase: CallPhase.reconnecting);
      await tester.pumpAndSettle();
      await mouse.up();
      await tester.pump(VoiceGate.keyTail);
      couch.setPeople([ann]);
      await tester.pumpAndSettle();
      expect(await isHeard(tester), isFalse);
      // The button works again.
      final again = await tester.startGesture(
        tester.getCenter(talk),
        kind: PointerDeviceKind.mouse,
      );
      expect(await isHeard(tester), isTrue);
      await again.up();
      expect(await isHeard(tester), isFalse);
    });

    testDesktop('has to press again after a reconnect', (tester) async {
      final mouse = await startWithMouse(tester);
      final ann = Couch.person('ann', 'Ann');
      couch.setPeople([ann], phase: CallPhase.reconnecting);
      await tester.pumpAndSettle();
      couch.setPeople([ann]);
      await tester.pumpAndSettle();
      expect(await isHeard(tester), isFalse);
      await mouse.up();
    });

    testDesktop('with a mouse is not heard once a game is in front', (
      tester,
    ) async {
      final mouse = await startWithMouse(tester);
      Couch.inFront(tester, isIt: false);
      await tester.pump();
      expect(couch.it.calls.state.value.isMicrophoneOpen, isFalse);
      Couch.inFront(tester);
      expect(await isHeard(tester), isFalse);
      await mouse.up();
    });

    testDesktop('is not heard once the button is gone', (tester) async {
      final mouse = await startWithMouse(tester);
      couch.it.settings.interface = null;
      await tester.pumpAndSettle();
      expect(talk, findsNothing);
      expect(await isHeard(tester), isFalse);
      await mouse.up();
    });

    testWidgets('is not heard once a window opens over the button', (
      tester,
    ) async {
      final heard = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Pick(
            label: 'Talk',
            onHold: (isHeld) => heard.add(isHeld ? 'open' : 'closed'),
            onLetGo: () => heard.add('closed at once'),
            child: const Text('Talk'),
          ),
        ),
      );
      final finger = await tester.startGesture(
        tester.getCenter(find.text('Talk')),
      );
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('Talk')),
          builder: (_) => const Text('Over it'),
        ),
      );
      await tester.pumpAndSettle();
      expect(heard, ['open', 'closed at once']);
      await finger.up();
      expect(heard, hasLength(2));
    });
  });

  testDesktop('Someone compares the code of a person with a gamepad', (
    tester,
  ) async {
    couch.it.api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann'),
      Member(id: 'tess', username: 'tess.l', displayName: 'Tess'),
    ];
    couch.it.calls.personCodes['tess:1'] = _code;
    await couch.open(tester);
    await couch.join(tester, 'Workshop');
    couch.setPeople([Couch.person('ann', 'Ann'), Couch.person('tess', 'Tess')]);
    await tester.pumpAndSettle();
    await couch.go(tester, PadButton.right, 'Tess');
    await couch.press(tester, PadButton.select);
    await couch.go(tester, PadButton.down, 'Code not compared');
    await couch.press(tester, PadButton.select);
    // The careful answer first, and no way to say yes in the first moment.
    expect(Couch.selected, 'Cancel');
    expect(find.text('60000').hitTestable(), findsOne);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    // Nobody has to scroll to see all of the code.
    for (final group in _code.split(' ')) {
      expect(find.text(group).hitTestable(), findsOne);
    }
    // The text below it can be read too, although there is nothing to select.
    final end = find.textContaining('You each confirm for yourselves');
    await couch.press(tester, PadButton.down);
    expect(end.hitTestable(), findsOne);
    expect(
      tester.getBottomLeft(end).dy,
      lessThan(tester.getTopLeft(find.text('Cancel')).dy),
    );
    await couch.go(tester, PadButton.right, 'Codes match');
    await couch.press(tester, PadButton.select);
    expect(
      find.textContaining('is verified', findRichText: true),
      findsWidgets,
    );
    await couch.press(tester, PadButton.back);
    expect(find.byType(Dialog), findsNothing);
  });

  group('Starting', () {
    late Settings settings;
    setUp(() {
      settings = Settings(FakeSettingsStore());
      Couch.prepare(settings);
      settings.interface = null;
    });

    test('is in the normal view unless someone chose otherwise', () {
      expect(startBigScreen(settings, isGamingMode: false), isFalse);
      expect(settings.interface, isNull);
      // Chosen for one time only.
      settings.interface = BigScreen.id;
      startBigScreen(settings, isGamingMode: false);
      expect(settings.interface, isNull);
      settings.startsInBigScreen = true;
      expect(startBigScreen(settings, isGamingMode: false), isFalse);
      expect(settings.interface, BigScreen.id);
    });

    test('asks once in the gaming mode of Steam', () {
      expect(startBigScreen(settings, isGamingMode: true), isTrue);
      expect(settings.interface, BigScreen.id);
      settings
        ..startsInBigScreen = false
        ..interface = null;
      expect(startBigScreen(settings, isGamingMode: true), isFalse);
      expect(settings.interface, isNull);
    });

    test('changes nothing before it is ready for everyone', () {
      settings
        ..startsInBigScreen = true
        ..triesLater = false;
      expect(startBigScreen(settings, isGamingMode: true), isFalse);
      expect(settings.interface, isNull);
    });

    test('knows the gaming mode of Steam', () {
      expect(isSteamGamingMode({'SteamGamepadUI': '1'}), isTrue);
      expect(isSteamGamingMode({'XDG_CURRENT_DESKTOP': 'gamescope'}), isTrue);
      expect(isSteamGamingMode({'XDG_CURRENT_DESKTOP': 'KDE'}), isFalse);
    });

    for (final (answer, starts) in [
      ('Use it on this device', true),
      ('Normal view', false),
    ]) {
      testDesktop('takes the answer "$answer"', (tester) async {
        couch.it.asksForBigScreen = true;
        await couch.open(tester);
        expect(find.text('Use the big screen mode here?'), findsOne);
        await couch.go(tester, PadButton.down, answer);
        await couch.press(tester, PadButton.select);
        await tester.pumpAndSettle();
        expect(couch.it.settings.startsInBigScreen, starts);
        expect(find.byType(ChannelList), starts ? findsNothing : findsOne);
      });
    }
  });

  testDesktop('Someone with a mouse finds the way back at once', (
    tester,
  ) async {
    await couch.open(tester);
    await couch.press(tester, PadButton.down);
    expect(button('Normal view'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 400));
    await mouse.moveTo(const Offset(520, 420));
    await tester.pumpAndSettle();
    await tapOn(tester, button('Normal view'));
    expect(couch.it.settings.interface, isNull);
    await mouse.removePointer();
  });
}
