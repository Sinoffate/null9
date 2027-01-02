import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/celebrations/fallen_paper.dart';
import 'package:null9/celebrations/falling_paper.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  var seen = 0;
  setUp(() => seen = 0);

  Widget paper({
    bool isNew = true,
    bool isStill = false,
    double above = 0,
    ScrollController? scroll,
  }) => MediaQuery(
    data: MediaQueryData(disableAnimations: isStill),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            SizedBox(height: above),
            SizedBox(
              width: 90,
              height: 150,
              child: FallingPaper(isNew: isNew, onSeen: () => seen++),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    ),
  );

  testWidgets('falls once for 2 seconds, and then lies still', (tester) async {
    await tester.pumpWidget(paper());
    await tester.pump();
    expect(seen, 1);
    await tester.pump(const Duration(milliseconds: 1900));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(paper(isNew: false));
    await tester.pumpWidget(paper());
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(seen, 1);
  });

  testWidgets('lies still for who saw it', (tester) async {
    await tester.pumpWidget(paper(isNew: false));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(seen, 0);
  });

  testWidgets('never moves for who wants less motion', (tester) async {
    await tester.pumpWidget(paper(isStill: true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(seen, 1);
  });

  testWidgets('waits until it is on screen', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(paper(above: 900, scroll: scroll));
    await tester.pump();
    expect((seen, tester.hasRunningAnimations), (0, false));
    scroll.jumpTo(700);
    await tester.pump();
    await tester.pump();
    expect((seen, tester.hasRunningAnimations), (1, true));
    await tester.pumpAndSettle();
  });

  testWidgets('waits until the window is in front', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpWidget(paper());
    await tester.pump();
    expect(seen, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(seen, 1);
    await tester.pumpAndSettle();
  });

  test('a start of the app does not forget what fell', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store);
    await settings.load();
    final fallen = FallenPaper(settings);
    expect(fallen.isNew('s1', 7), isTrue);
    fallen.fell('s1', 7);
    expect(fallen.isNew('s1', 7), isFalse);
    await pumpEventQueue();

    final later = Settings(store);
    await later.load();
    final after = FallenPaper(later);
    expect(after.isNew('s1', 7), isFalse);
    // Someone who scrolls up to an older one saw a newer one already.
    expect(after.isNew('s1', 6), isFalse);
    expect(after.isNew('s1', 8), isTrue);
    expect(after.isNew('s2', 7), isTrue);
    after.fell('s1', 3);
    expect(after.isNew('s1', 7), isFalse);
  });

  test('without settings, it is new once', () {
    final fallen = FallenPaper(null)..fell('s1', 7);
    expect(fallen.isNew('s1', 7), isFalse);
  });
}
