import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/keep_light/stillness.dart';
import 'package:null9/keep_light/waiting.dart';

import 'light_binding.dart';

void main() {
  LightTestBinding();

  Future<void> show(
    WidgetTester tester, {
    required bool isLight,
    Widget child = const SizedBox(),
  }) => tester.pumpWidget(
    MaterialApp(
      home: Stillness(
        isLight: isLight,
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );

  testWidgets('lasts as long as the switch is on', (tester) async {
    bool isStill() =>
        MediaQuery.disableAnimationsOf(tester.element(find.byType(Scaffold)));
    await show(tester, isLight: false);
    expect(isStill(), isFalse);
    expect(SemanticsBinding.instance.disableAnimations, isFalse);
    expect(EditableText.debugDeterministicCursor, isFalse);
    await show(tester, isLight: true);
    expect(isStill(), isTrue);
    expect(SemanticsBinding.instance.disableAnimations, isTrue);
    expect(EditableText.debugDeterministicCursor, isTrue);
    await show(tester, isLight: false);
    expect(isStill(), isFalse);
    expect(SemanticsBinding.instance.disableAnimations, isFalse);
    await show(tester, isLight: true);
    await tester.pumpWidget(const SizedBox());
    expect(SemanticsBinding.instance.disableAnimations, isFalse);
    expect(EditableText.debugDeterministicCursor, isFalse);
  });

  for (final (name, waiting, shown) in const [
    ('ring', WaitingRing(semanticsLabel: 'Loads'), CircularProgressIndicator),
    ('bar', WaitingBar(semanticsLabel: 'Loads'), LinearProgressIndicator),
  ]) {
    testWidgets('a $name turns, or stands still and says the same', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await show(tester, isLight: false, child: waiting);
      expect(find.byType(shown), findsOneWidget);
      expect(find.bySemanticsLabel('Loads'), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);
      await show(tester, isLight: true, child: waiting);
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
      final said = tester.getSemantics(find.bySemanticsLabel('Loads'));
      // Not how far it is, which nobody knows.
      expect(said.value, isEmpty);
      semantics.dispose();
    });
  }
}
