import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/keep_light/light_offer.dart';
import 'package:null9/keep_light/slow_watch.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _question = 'Null9 runs slowly here. Keep it light?';

void main() {
  late OpenApp it;
  late DateTime now;
  setUp(() {
    now = DateTime.utc(2027);
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..movesLess = false
      ..now = (() => now);
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  final question = find.textContaining(_question, findRichText: true);
  SlowWatch watchOf(WidgetTester tester) =>
      tester.widget<LightOffer>(find.byType(LightOffer)).watch;

  Future<void> use(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
  }

  /// One second in which the app draws [count] pictures that take [each].
  void draw(
    WidgetTester tester,
    Duration each, {
    int count = 12,
    bool isRaster = true,
  }) {
    final wall = now.microsecondsSinceEpoch;
    final took = each.inMicroseconds;
    // Nobody listens where nothing has to be measured.
    tester.binding.platformDispatcher.onReportTimings?.call([
      for (var n = 0; n < count; n++)
        FrameTiming(
          vsyncStart: 0,
          buildStart: 0,
          buildFinish: isRaster ? 1000 : took,
          rasterStart: isRaster ? 1000 : took,
          rasterFinish: isRaster ? 1000 + took : took + 1000,
          rasterFinishWallTime: wall + n,
        ),
    ]);
  }

  Future<void> spend(
    WidgetTester tester,
    int seconds,
    Duration each, {
    bool isUsed = true,
    bool isRaster = true,
  }) async {
    for (var n = 0; n < seconds; n++) {
      now = now.add(const Duration(seconds: 1));
      if (isUsed) await use(tester);
      draw(tester, each, isRaster: isRaster);
    }
    await tester.pump();
  }

  const slow = Duration(milliseconds: 60);
  const quick = Duration(milliseconds: 9);

  for (final isRaster in [true, false]) {
    testDesktop(
      'asks after ten slow seconds, by the ${isRaster ? 'drawing' : 'building'}',
      (tester) async {
        await it.open(tester);
        await spend(tester, 9, slow, isRaster: isRaster);
        expect(question, findsNothing);
        await spend(tester, 2, slow, isRaster: isRaster);
        expect(question, findsOneWidget);
      },
    );
  }

  testDesktop('never asks on a fast computer, also with a hitch now and then', (
    tester,
  ) async {
    await it.open(tester);
    for (var n = 0; n < 60; n++) {
      await spend(tester, 1, slow);
      await spend(tester, 3, quick);
    }
    await spend(tester, 200, quick);
    expect(question, findsNothing);
  });

  testDesktop('takes a slow screen for no slow computer', (tester) async {
    tester.view.display.refreshRate = 30;
    addTearDown(tester.view.display.resetRefreshRate);
    await it.open(tester);
    await spend(tester, 30, const Duration(milliseconds: 40));
    expect(question, findsNothing);
  });

  testDesktop('does not count what nobody sees or uses', (tester) async {
    await it.open(tester);
    await spend(tester, 1, slow);
    now = now.add(const Duration(seconds: 10));
    await spend(tester, 30, slow, isUsed: false);
    expect(question, findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await spend(tester, 30, slow);
    expect(question, findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testDesktop('"Yes" counts at once, and can be taken back', (tester) async {
    await it.open(tester);
    await spend(tester, 11, slow);
    await tapOn(tester, button('Yes'));
    expect(it.settings.keepsLight, isTrue);
    expect(question, findsNothing);
    await tapOn(tester, button('Undo'));
    expect(it.settings.keepsLight, isFalse);
    expect(button('Undo'), findsNothing);
    await spend(tester, 30, slow);
    expect(question, findsNothing);
  });

  testDesktop('says what "Yes" did only for a moment', (tester) async {
    await it.open(tester);
    await spend(tester, 11, slow);
    await tapOn(tester, button('Yes'));
    await tester.pump(const Duration(seconds: 11));
    expect(button('Undo'), findsNothing);
    expect(it.settings.keepsLight, isTrue);
  });

  testDesktop('never asks again after "No", also at the next start', (
    tester,
  ) async {
    await it.open(tester);
    await spend(tester, 11, slow);
    await tapOn(tester, button('No'));
    expect(question, findsNothing);
    expect(it.settings.keepsLight, isFalse);
    await tapOn(tester, find.byTooltip('Close this message'));
    await spend(tester, 30, slow);
    expect(question, findsNothing);

    final saved = it.store.saved!;
    expect(saved, contains('light.refused'));
    await tester.pumpWidget(const SizedBox());
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..movesLess = false
      ..now = (() => now);
    it.store.saved = saved;
    await it.settings.load();
    it.settings.isTestVersion = true;
    expect(it.settings.triesLater, isTrue);
    await it.open(tester);
    await spend(tester, 30, slow);
    expect(question, findsNothing);
  });

  testDesktop('does not ask someone who turned it off', (tester) async {
    await it.open(tester);
    it.settings
      ..keepsLight = true
      ..keepsLight = false;
    await spend(tester, 30, slow);
    expect(question, findsNothing);
  });

  const sharing = CallState(
    phase: CallPhase.inCall,
    notPrivate: null,
    shares: [CallShare(id: 's', name: 'Ann', isMine: true, isEncrypted: true)],
  );

  testDesktop('neither measures nor asks during an own share', (tester) async {
    await it.open(tester);
    it.calls.state.value = sharing;
    await tester.pump();
    await spend(tester, 30, slow);
    expect(question, findsNothing);
    it.calls.state.value = const CallState();
    await tester.pumpAndSettle();
    expect(question, findsNothing);
    await spend(tester, 11, slow);
    expect(question, findsOneWidget);
    // It steps aside for a share, and waits for an answer after it.
    it.calls.state.value = sharing;
    await tester.pumpAndSettle();
    expect(question, findsNothing);
    it.calls.state.value = const CallState();
    await tester.pumpAndSettle();
    expect(question, findsOneWidget);
  });

  testDesktop('waits while something else is in its place', (tester) async {
    await it.open(tester);
    it.session.callNotice = 'The call broke down.';
    it.session.selectChannel('roadmap');
    await tester.pumpAndSettle();
    await spend(tester, 11, slow);
    expect(watchOf(tester).step, OfferStep.asks);
    expect(question, findsNothing);
  });

  testDesktop('is not there without the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await spend(tester, 30, slow);
    expect(question, findsNothing);
  });

  testDesktop('has nothing to offer where the system asks for less motion', (
    tester,
  ) async {
    it.movesLess = true;
    await it.open(tester);
    await spend(tester, 30, slow);
    expect(question, findsNothing);
  });

  testWidgets('fits on a phone, also with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    it.watcher = null;
    await it.open(tester, size: phone);
    await spend(tester, 11, slow);
    expect(tester.takeException(), isNull);
    await tapOn(tester, button('No'));
    expect(it.settings.refusesLight, isTrue);
    await tester.pump(const Duration(seconds: 11));
  });
}
