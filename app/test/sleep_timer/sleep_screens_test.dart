import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/interfaces/edge_bar_interface.dart';
import 'package:null9/notifications/system_notices.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/theme/reading.dart';

import '../interfaces/fake_edge.dart';
import '../notifications/fake_phone.dart';
import '../permissions/open_app.dart';

CallState _call({bool isTalking = false, bool isSharing = false}) => CallState(
  phase: CallPhase.inCall,
  isMicrophoneOpen: true,
  people: [
    CallPerson(
      id: 'ann:1',
      name: 'Ann',
      isMe: true,
      isMuted: false,
      isEncrypted: true,
      isTalking: isTalking,
    ),
  ],
  shares: [
    if (isSharing)
      const CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
  ],
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  /// It is 22:40 once the person is in the call.
  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    var before = Duration.zero;
    final opened = tester.binding.clock.now();
    it.now = () => DateTime(
      2026,
      12,
      30,
      22,
      40,
    ).add(tester.binding.clock.now().difference(opened) - before);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    await tester.pumpAndSettle();
    before = tester.binding.clock.now().difference(opened);
  }

  Future<void> openWindow(WidgetTester tester) async {
    await tapOn(tester, find.text('More').last);
    await tapOn(tester, find.text('Sleep timer…'));
  }

  Future<void> set(WidgetTester tester, {String choice = '1 hour'}) async {
    await openWindow(tester);
    await tapOn(tester, find.text(choice));
    await tapOn(tester, button('Set it'));
  }

  Future<void> pass(
    WidgetTester tester, {
    int minutes = 0,
    int seconds = 0,
  }) async {
    await tester.pump(Duration(minutes: minutes, seconds: seconds));
    await tester.pumpAndSettle();
  }

  const quiet = 'When I have been quiet for a while';
  final question = find.textContaining(RegExp(r'^Leaving in \d+ seconds?$'));

  testDesktop('is there only with the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await join(tester);
    await tapOn(tester, find.text('More').last);
    expect(find.text('Record this call'), findsOneWidget);
    expect(find.text('Sleep timer…'), findsNothing);
  });

  for (final (name, size, platform) in const [
    ('a phone', phone, TargetPlatform.android),
    ('a desktop', desktop, TargetPlatform.linux),
  ]) {
    testWidgets(
      'With the widest text, $name asks at the end and keeps the call '
      'in view',
      (tester) async {
        it.settings.reading = const Reading(
          space: TextSpace.widest,
          isWholeApp: true,
        );
        await join(tester, size: size);
        await openWindow(tester);
        if (size == phone) {
          // The buttons are at the end of the page.
          await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
          await tester.pumpAndSettle();
        }
        await tapOn(tester, button('Set it'));
        await pass(tester, minutes: 59, seconds: 10);
        expect(question.hitTestable(), findsOneWidget);
        for (final label in ['Mute', 'Deafen', 'Leave']) {
          expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
        }
        await tapOn(tester, button('Stay'));
        expect(question, findsNothing);
        expect(it.session.callChannel, isNotNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testDesktop('is set in a window, changed and turned off', (tester) async {
    await join(tester);
    await openWindow(tester);
    expect(
      find.textContaining('You leave Staff room today at 11:40 PM.'),
      findsOne,
    );
    await tapOn(tester, find.text('2 hours'));
    expect(
      find.textContaining('You leave Staff room tomorrow at 12:40 AM.'),
      findsOne,
    );
    await tapOn(tester, button('Cancel'));
    expect(find.textContaining('Leaving at'), findsNothing);
    await set(tester);
    expect(find.text('Leaving at 11:40 PM'), findsOneWidget);
    await tapOn(tester, button('Change'));
    expect(button('Cancel'), findsNothing);
    await tapOn(tester, button('Turn it off'));
    expect(find.textContaining('Leaving at'), findsNothing);
    expect(it.session.callChannel, isNotNull);
  });

  testDesktop('takes a time of the day', (tester) async {
    await join(tester);
    await openWindow(tester);
    await tapOn(tester, find.text('At a time…'));
    // It offers what is chosen so far.
    await tapOn(tester, find.text('OK'));
    expect(find.text('At 11:40 PM'), findsOneWidget);
    await tapOn(tester, button('Set it'));
    expect(find.text('Leaving at 11:40 PM'), findsOneWidget);
  });

  testDesktop('mutes only if the person asks for it', (tester) async {
    await join(tester);
    await set(tester);
    expect(it.calls.state.value.isMuted, isFalse);
    await tapOn(tester, button('Change'));
    await tapOn(tester, find.text('Mute me now'));
    expect(it.calls.state.value.isMuted, isFalse);
    await tapOn(tester, button('Set it'));
    expect(it.calls.state.value.isMuted, isTrue);
    await tapOn(tester, button('Change'));
    expect(find.text('Mute me now'), findsNothing);
  });

  testDesktop('waiting for quiet says what counts, and how long it is', (
    tester,
  ) async {
    await join(tester);
    await set(tester, choice: quiet);
    expect(find.text('Leaving if quiet, 30 min'), findsOneWidget);
    await pass(tester, minutes: 6);
    expect(find.text('Leaving if quiet, 24 min'), findsOneWidget);
    await tapOn(tester, button('Change'));
    expect(
      find.textContaining('While you are muted, that counts as quiet.'),
      findsOneWidget,
    );
  });

  testDesktop('says that it ends a share, also one that begins later', (
    tester,
  ) async {
    await join(tester);
    await set(tester);
    expect(find.text('Your share ends then too'), findsNothing);
    it.calls.state.value = _call(isSharing: true);
    await tester.pumpAndSettle();
    expect(find.text('Your share ends then too'), findsOneWidget);
    await tapOn(tester, button('Change'));
    expect(
      find.text('You share your screen. That ends then too.'),
      findsOneWidget,
    );
  });

  testDesktop('asks in the last minute, and "Stay" turns it off', (
    tester,
  ) async {
    await join(tester);
    await set(tester);
    final focus = FocusManager.instance.primaryFocus;
    await pass(tester, minutes: 59, seconds: 12);
    expect(question, findsOneWidget);
    // It takes no focus, so that no key meant for something else answers it.
    expect(FocusManager.instance.primaryFocus, focus);
    expect(it.notices.visible, isEmpty);
    await tapOn(tester, button('Stay'));
    expect(question, findsNothing);
    expect(find.text('You stay. The timer is off'), findsOneWidget);
    await pass(tester, seconds: 11);
    expect(find.text('You stay. The timer is off'), findsNothing);
    expect(it.session.callChannel, isNotNull);
  });

  testDesktop('leaves, says when, and joins again only by a press', (
    tester,
  ) async {
    await join(tester);
    await set(tester);
    await pass(tester, minutes: 60);
    expect(it.session.callChannel, isNull);
    expect(find.text('You left Staff room at 11:40 PM'), findsOneWidget);
    expect(find.text('Your sleep timer ended.'), findsOneWidget);
    await pass(tester, minutes: 60);
    expect(it.session.callChannel, isNull);
    await tapOn(tester, button('Join again'));
    expect(it.session.callChannel!.id, 'room');
    expect(find.textContaining('You left Staff room'), findsNothing);
  });

  testDesktop('"Leave now" leaves, and "Close" puts the words away', (
    tester,
  ) async {
    await join(tester);
    await set(tester);
    await pass(tester, minutes: 59, seconds: 12);
    await tapOn(tester, button('Leave now'));
    expect(it.session.callChannel, isNull);
    await tapOn(tester, button('Close'));
    expect(find.textContaining('You left Staff room'), findsNothing);
  });

  testDesktop('can be set again in the next call', (tester) async {
    await join(tester);
    await set(tester);
    await it.session.rejoinCall();
    await tester.pumpAndSettle();
    expect(find.text('The sleep timer is off'), findsOneWidget);
    await tapOn(tester, button('Set it again'));
    expect(find.text('Leaving at 11:40 PM'), findsOneWidget);
  });

  testDesktop('a window left open sets nothing after the call', (tester) async {
    await join(tester);
    await openWindow(tester);
    await it.session.leaveCall();
    await tester.pumpAndSettle();
    expect(find.text('Sleep timer'), findsNothing);
  });

  group('while Null9 is not in front', () {
    void turn(WidgetTester tester, List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);
    void show(WidgetTester tester) => turn(tester, const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    void hide(WidgetTester tester) {
      turn(tester, const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);
    }

    testDesktop('a silent notification asks, and is answered there', (
      tester,
    ) async {
      await join(tester);
      await set(tester);
      hide(tester);
      await pass(tester, minutes: 59, seconds: 1);
      final Notice notice = it.notices.visible.values.single;
      expect(notice.title, 'Leaving in 1 minute');
      expect(notice.isSilent, isTrue);
      expect(notice.isPrivate, isFalse);
      expect(notice.actions.map((one) => one.label), ['Stay', 'Leave now']);
      it.notices.press(notice.id, notice.actions.first.id);
      await tester.pump();
      expect(it.notices.visible, isEmpty);
      await pass(tester, minutes: 5);
      expect(it.session.callChannel, isNotNull);
      show(tester);
      await tester.pumpAndSettle();
    });

    testWidgets('a phone says afterwards that it left, and names nobody', (
      tester,
    ) async {
      it.phone = FakePhone();
      await join(tester, size: phone);
      await set(tester);
      hide(tester);
      expect(it.phone!.awake, isNotEmpty);
      await pass(tester, minutes: 60);
      expect(it.session.callChannel, isNull);
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'You left the call at 11:40 PM');
      expect(notice.body, 'Your sleep timer ended.');
      expect((notice.isSilent, notice.isPrivate), (true, false));
      expect(notice.actions, isEmpty);
      show(tester);
      await tester.pump();
      it.live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(it.notices.visible, isEmpty);
      expect(find.text('You left Staff room at 11:40 PM'), findsOneWidget);
    });

    testDesktop('a computer says it only in the window', (tester) async {
      await join(tester);
      await set(tester);
      hide(tester);
      await pass(tester, minutes: 60);
      expect(it.session.callChannel, isNull);
      expect(it.notices.visible, isEmpty);
      show(tester);
      await tester.pumpAndSettle();
      expect(find.text('You left Staff room at 11:40 PM'), findsOneWidget);
    });
  });

  testDesktop('the edge bar opens by itself for the last minute', (
    tester,
  ) async {
    await join(tester);
    await set(tester);
    FakeEdge();
    it.settings.interface = edgeBarInterface.id;
    await tester.pumpAndSettle();
    expect(question.hitTestable(), findsNothing);
    await pass(tester, minutes: 59, seconds: 12);
    expect(question.hitTestable(), findsOneWidget);
    await tapOn(tester, button('Stay'));
    expect(question, findsNothing);
  });

  testDesktop('the command line has /sleep', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await join(tester);
    Future<void> run(String text) async {
      await tester.enterText(
        find.descendant(
          of: find.byType(CommandLine),
          matching: find.byType(EditableText),
        ),
        text,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await run('/sleep 45');
    expect(find.text('You leave the call in 45 minutes.'), findsOneWidget);
    expect(find.text('Leaving at 11:25 PM'), findsOneWidget);
    await run('/sleep off');
    expect(find.text('Leaving at 11:25 PM'), findsNothing);
    await it.session.leaveCall();
    await tester.pumpAndSettle();
    await run('/sleep 45');
    expect(find.textContaining('You are not in a call.'), findsOneWidget);
  });

  for (final (size, scale) in [
    (desktop, 1.0),
    (desktop, 2.0),
    (phone, 1.0),
    (phone, 2.0),
    (const Size(844, 390), 1.0),
  ]) {
    testWidgets('is readable at $size with text of $scale', (tester) async {
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        final e = tester.takeException();
        if (e != null) debugPrint((e as FlutterError).toStringDeep());
        expect(e, isNull);
      }

      await join(tester, size: size);
      await openWindow(tester);
      await check();
      if (scale > 1 && size == phone) {
        // The buttons are at the end of the page.
        await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
        await tester.pumpAndSettle();
      }
      await tapOn(tester, button('Set it'));
      await check();
      await pass(tester, minutes: 59, seconds: 12);
      expect(question, findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Leaving in one minute. Press Stay to stay in the call.',
        ),
        findsOneWidget,
      );
      // Whatever it takes, the buttons of the call stay in reach.
      expect(find.bySemanticsLabel('Leave call').hitTestable(), findsOne);
      await check();
      await pass(tester, minutes: 1);
      expect(find.text('Your sleep timer ended.'), findsOneWidget);
      await check();
      handle.dispose();
    });
  }
}
