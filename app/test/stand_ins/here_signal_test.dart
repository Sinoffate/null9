import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/stand_ins/here_signal.dart';

void main() {
  const inFront = AppLifecycleState.resumed;
  late int said;
  ApiException? problem;
  Completer<void>? slow;

  setUp(() {
    said = 0;
    problem = null;
    slow = null;
  });

  Future<HereSignal> start(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.expand());
    tester.binding.handleAppLifecycleStateChanged(inFront);
    final use = AppUse();
    final here = HereSignal(() async {
      said++;
      await slow?.future;
      if (problem case final problem?) throw problem;
    }, uses: use.uses);
    addTearDown(use.dispose);
    return here;
  }

  void go(WidgetTester tester, AppLifecycleState state) =>
      tester.binding.handleAppLifecycleStateChanged(state);

  Future<void> click(WidgetTester tester) async {
    await tester.tapAt(const Offset(9, 9));
    await tester.pump();
  }

  // The three cases of docs/stepping-in.md, "How it is tested", number 12.
  testWidgets('only a window in front that someone uses says "I\'m here"', (
    tester,
  ) async {
    final here = await start(tester);
    for (final behind in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      go(tester, behind);
      await click(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump(const Duration(hours: 3));
      expect(said, 0, reason: '$behind');
    }

    go(tester, inFront);
    await tester.pump(const Duration(hours: 3));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(const Offset(20, 20));
    await tester.pump(const Duration(hours: 3));
    expect(said, 0);

    await mouse.down(const Offset(20, 20));
    await mouse.up();
    await mouse.removePointer();
    await tester.pump();
    expect(said, 1);
    here.dispose();
  });

  testWidgets('a key and a touch count as well', (tester) async {
    final here = await start(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    expect(said, 1);
    go(tester, AppLifecycleState.inactive);
    go(tester, inFront);
    await tester.tapAt(const Offset(9, 9));
    await tester.pump();
    expect(said, 2);
    here.dispose();
  });

  testWidgets('what someone presses with a screen reader counts', (
    tester,
  ) async {
    final here = await start(tester);
    void act(SemanticsAction type) =>
        tester.platformDispatcher.onSemanticsActionEvent!(
          SemanticsActionEvent(
            type: type,
            viewId: tester.view.viewId,
            nodeId: 0,
          ),
        );
    // The reader sends this by itself while it reads.
    act(SemanticsAction.didGainAccessibilityFocus);
    await tester.pump();
    expect(said, 0);
    act(SemanticsAction.tap);
    await tester.pump();
    expect(said, 1);
    here.dispose();
  });

  testWidgets('it says so once an hour at most', (tester) async {
    final here = await start(tester);
    for (var i = 0; i < 5; i++) {
      await click(tester);
      await tester.pump(const Duration(minutes: 11));
    }
    expect(said, 1);
    await tester.pump(const Duration(minutes: 6));
    expect(said, 1, reason: 'never by itself');
    await click(tester);
    expect(said, 2);
    here.dispose();
  });

  testWidgets('it tries again until it arrives', (tester) async {
    final here = await start(tester);
    problem = ApiException.offline;
    await click(tester);
    expect(said, 1);
    expect(here.isWaiting.value, isTrue);
    await click(tester);
    expect(said, 1, reason: 'a click does not hurry it');
    await tester.pump(const Duration(seconds: 31));
    expect(said, 2);
    await tester.pump(const Duration(hours: 1));
    expect(said, inInclusiveRange(7, 10));
    said = 0;

    problem = null;
    here.reconnected();
    await tester.pump();
    expect(said, 1);
    expect(here.isWaiting.value, isFalse);
    here.reconnected();
    await tester.pump(const Duration(hours: 5));
    expect(said, 1);
    here.dispose();
  });

  testWidgets('an older server is asked again after an hour', (tester) async {
    final here = await start(tester);
    problem = const ApiException(ApiProblem.notFound, 'Nothing here.');
    await click(tester);
    await tester.pump(const Duration(minutes: 50));
    await click(tester);
    expect(said, 1);
    expect(here.isWaiting.value, isFalse);
    await tester.pump(const Duration(minutes: 11));
    await click(tester);
    expect(said, 2);
    here.dispose();
  });

  testWidgets('one that is under way is enough', (tester) async {
    final here = await start(tester);
    slow = Completer();
    await click(tester);
    await click(tester);
    expect(said, 1);
    here.dispose();
    slow!.complete();
    await tester.pump(const Duration(hours: 2));
    expect(said, 1);
  });
}
