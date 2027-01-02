import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/run_timer/open_run.dart';
import 'package:null9/run_timer/own_run.dart';
import 'package:null9/run_timer/run_card.dart';
import 'package:null9/run_timer/run_clock.dart';
import 'package:null9/run_timer/run_timer.dart';
import 'package:null9/run_timer/saved_runs.dart';
import 'package:null9/screens/encryption_sign.dart';

import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';
import 'runs.dart';

CallState _call({bool isSharing = false}) => CallState(
  phase: CallPhase.inCall,
  isMicrophoneOpen: true,
  people: const [
    CallPerson(
      id: 'ann:1',
      name: 'Ann',
      isMe: true,
      isMuted: false,
      isEncrypted: true,
      isTalking: false,
    ),
  ],
  shares: [
    if (isSharing)
      const CallShare(id: 'x', name: 'Mako', isMine: false, isEncrypted: true),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OpenApp it;
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });
  OpenRun open() => it.app.openRun;

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.calls.state.value = _call();
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Staff room').first);
  }

  Future<void> start(WidgetTester tester) async {
    if (find.text('Activities').evaluate().isEmpty) {
      await tapOn(tester, find.text('More').last);
    }
    await tapOn(tester, find.text('Activities').last);
    expect(find.text('For the evening'), findsOneWidget);
    await tapOn(tester, find.text('Run timer'));
  }

  for (final (name, size, platform) in const [
    ('a phone', phone, TargetPlatform.android),
    ('a desktop', desktop, TargetPlatform.linux),
  ]) {
    testWidgets(
      'on $name a run is set up, runs in the call and is posted',
      variant: TargetPlatformVariant.only(platform),
      (tester) async {
        it.settings.saveRun(lanternRoad());
        await join(tester, size: size);
        expect(find.byType(RunCard), findsNothing);
        await start(tester);
        if (size == phone) {
          // The buttons of the call stay in view.
          expect(find.text('Leave').hitTestable(), findsOneWidget);
        }
        await tapOn(tester, button('Open the timer'));
        expect(find.byType(RunCard), findsOneWidget);
        expect(find.text('Start').hitTestable(), findsOneWidget);
        // Whoever is in the call is still there.
        expect(find.textContaining('Ann'), findsWidgets);
        await tapOn(tester, button('Start'));
        for (var n = 0; n < 6; n++) {
          expect(find.text('Split').hitTestable(), findsOneWidget);
          await tester.tap(find.text('Split'));
          await tester.pumpAndSettle();
        }
        await tapOn(tester, button('Post in a channel…'));
        await tapOn(tester, button('Post it'));
        final posted = it.session.timelineOf(
          it.session.channelHere('netcode')!,
        );
        expect(
          posted.messages.last.body,
          startsWith('Lantern Road, any order in 0:0'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testDesktop('beside a shared screen it is a sign that opens it', (
    tester,
  ) async {
    await join(tester);
    open().open(lanternRoad());
    it.calls.state.value = _call(isSharing: true);
    await tester.pumpAndSettle();
    expect(find.byType(RunCard), findsNothing);
    await tapOn(tester, find.byType(RunSign));
    expect(find.byType(RunCard), findsOneWidget);
    await tapOn(tester, button('Start'));
    expect(open().timer!.phase, RunPhase.running);
    open().close();
    await tester.pumpAndSettle();
    // Its window has nothing left to show.
    expect(find.text('Run timer'), findsNothing);
    expect(find.byType(RunSign), findsNothing);
  });

  testDesktop('elsewhere, and after the call, a line in the panel opens it', (
    tester,
  ) async {
    await join(tester);
    open().open(lanternRoad());
    await tester.pumpAndSettle();
    // The page shows it already.
    expect(find.byType(RunCard), findsOneWidget);
    expect(find.byType(RunSign), findsNothing);
    await tapOn(tester, find.text('roadmap'));
    expect(find.byType(RunCard), findsNothing);
    expect(find.byType(RunSign), findsOneWidget);
    await it.session.leaveCall();
    await tester.pumpAndSettle();
    await tapOn(tester, find.byType(RunSign));
    expect(find.byType(RunCard), findsOneWidget);
    expect(find.byType(RunTime), findsOneWidget);
  });

  testDesktop('where the page shows no card, the timer opens in a window', (
    tester,
  ) async {
    it.settings.saveRun(lanternRoad());
    await join(tester);
    it.calls.state.value = _call(isSharing: true);
    await tester.pumpAndSettle();
    await start(tester);
    await tapOn(tester, button('Open the timer'));
    expect(find.text('Start').hitTestable(), findsOneWidget);
    // Only the one on the page, and none in the panel too.
    expect(find.byType(RunSign), findsOneWidget);
  });

  // The big screen has no activities.
  for (final interface in interfaces.where((one) => !one.isBigScreen)) {
    testDesktop('${interface.name} has a way to the timer', (tester) async {
      if (interface.isEdgeBar) FakeEdge();
      it.settings.interface = interface.id;
      await it.open(tester, size: const Size(1800, 1000));
      await it.session.joinCall(it.session.channelHere('room')!);
      it.calls.state.value = _call();
      await tester.pumpAndSettle();
      open().open(lanternRoad());
      await tester.pumpAndSettle();
      if (interface.isEdgeBar) {
        // Its bar has the call behind this sign.
        await tapOn(tester, find.byType(EncryptionSign).first);
      }
      if (find.byType(RunCard).evaluate().isNotEmpty) return;
      await tapOn(tester, find.byType(RunSign));
      expect(find.byType(RunCard), findsOneWidget);
    });
  }

  testWidgets('a phone shows it in the panel on every other page', (
    tester,
  ) async {
    await join(tester, size: phone);
    open().open(lanternRoad());
    await tester.pumpAndSettle();
    expect(find.byType(RunSign), findsNothing);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.byType(RunCard), findsNothing);
    await tapOn(tester, find.byType(RunSign));
    expect(find.text('Start').hitTestable(), findsOneWidget);
  });

  testDesktop('is there only with the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await join(tester);
    expect(find.text('Activities'), findsNothing);
  });

  testDesktop('the entry leads back to the timer that is open', (tester) async {
    await join(tester);
    open().open(lanternRoad());
    open().timer!.startOrSplit();
    it.calls.state.value = _call(isSharing: true);
    await tester.pumpAndSettle();
    await start(tester);
    expect(find.text('Split').hitTestable(), findsOneWidget);
  });
}
