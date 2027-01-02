import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/stream_reactions/floating_reactions.dart';

StreamReaction _of(String emoji, [int count = 1]) =>
    (emoji: emoji, customId: null, count: count);

void main() {
  late StreamController<List<StreamReaction>> news;
  setUp(() => news = StreamController.broadcast());
  tearDown(() => news.close());

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(800, 450),
    bool isStill = false,
    bool hasControls = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, disableAnimations: isStill),
          child: FloatingReactions(
            news: () => news.stream,
            own: () => null,
            hasControls: hasControls,
          ),
        ),
      ),
    );
  }

  Future<void> hear(WidgetTester tester, List<StreamReaction> all) async {
    news.add(all);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
  }

  testWidgets('one floats up and is gone after a moment', (tester) async {
    await open(tester);
    await hear(tester, [_of('🔥')]);
    final start = tester.getCenter(find.text('🔥'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(find.text('🔥')).dy, lessThan(start.dy - 50));
    await tester.pumpAndSettle();
    expect(find.text('🔥'), findsNothing);
  });

  testWidgets('many of the same are one with a number', (tester) async {
    await open(tester);
    await hear(tester, [_of('🔥', 3), _of('👍')]);
    await hear(tester, [_of('🔥', 9)]);
    expect(find.text('🔥'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('👍'), findsOneWidget);
    expect(find.text('1'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a flood shows no more than a few', (tester) async {
    await open(tester);
    for (var second = 0; second < 20; second++) {
      await hear(tester, [for (var n = 0; n < 20; n++) _of('$second-$n', 25)]);
    }
    expect(find.text('25').evaluate().length, FloatingReactions.most);
    await tester.pumpAndSettle();
    expect(find.text('25'), findsNothing);
  });

  testWidgets('they stay away from the top, where the controls are', (
    tester,
  ) async {
    for (final size in const [Size(800, 450), Size(390, 219)]) {
      await open(tester, size: size);
      await hear(tester, [for (var n = 0; n < 12; n++) _of('$n')]);
      final area = tester.getRect(find.byType(Flow));
      expect(area.top, greaterThanOrEqualTo(64));
      expect(area.left, greaterThan(size.width / 2));
      await tester.pumpAndSettle();
    }
    // A small tile has no room for them.
    await open(tester, size: const Size(176, 99));
    await hear(tester, [_of('🔥')]);
    expect(find.text('🔥'), findsNothing);
  });

  testWidgets('none covers another at first', (tester) async {
    for (final (size, hasControls) in const [
      (Size(800, 450), true),
      (Size(390, 219), true),
      // The preview of the host.
      (Size(236, 133), false),
    ]) {
      await open(tester, size: size, hasControls: hasControls);
      await hear(tester, [_of('🔥', 9), _of('👏', 3), _of('😂', 2)]);
      final each = [
        for (final emoji in ['🔥', '👏', '😂'])
          tester.getRect(
            find
                .ancestor(
                  of: find.text(emoji),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          ),
      ];
      expect(each[0].overlaps(each[1]), isFalse, reason: '$size');
      expect(each[1].overlaps(each[2]), isFalse, reason: '$size');
      expect(each[0].overlaps(each[2]), isFalse, reason: '$size');
      await tester.pumpAndSettle();
    }
  });

  testWidgets('without animations they stand in one line with their number', (
    tester,
  ) async {
    await open(tester, isStill: true);
    await hear(tester, [_of('🔥', 3), _of('👍')]);
    final start = tester.getCenter(find.text('🔥'));
    expect(tester.getCenter(find.text('👍')).dy, start.dy);
    for (var n = 0; n < 9; n++) {
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
    await hear(tester, [_of('🔥', 9)]);
    expect(find.text('12'), findsOneWidget);
    expect(tester.getCenter(find.text('🔥')).dy, start.dy);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('👍'), findsNothing);
    expect(find.text('🔥'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('🔥'), findsNothing);
  });

  testWidgets('a flood without animations stays in its line', (tester) async {
    for (final size in const [Size(800, 450), Size(390, 219)]) {
      await open(tester, size: size, isStill: true);
      await hear(tester, [for (var n = 0; n < 40; n++) _of('$n', 250)]);
      expect(tester.takeException(), isNull);
      expect(find.text('39'), findsOneWidget);
      expect(
        find.text('250').evaluate().length,
        lessThan(FloatingReactions.most),
      );
      await tester.pump(const Duration(seconds: 11));
      expect(find.text('250'), findsNothing);
    }
  });
}
