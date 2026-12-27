import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/raised_border.dart';

void main() {
  final raised = Palette.of(Look.standard.copyWith(corners: Corners.raised));

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: raised.theme,
      home: Center(child: child),
    ),
  );

  PaintPatternPredicate draws(Color colour) =>
      (method, arguments) =>
          method == #drawPath &&
          (arguments[1] as Paint).color.toARGB32() == colour.toARGB32();

  testWidgets('gives buttons a light and a dark edge', (tester) async {
    for (final button in [
      FilledButton(onPressed: () {}, child: const Text('Go')),
      OutlinedButton(onPressed: () {}, child: const Text('Go')),
    ]) {
      await show(tester, button);
      await tester.pumpAndSettle();
      expect(
        tester.renderObject(find.byWidget(button)),
        paints
          ..something(draws(const Color(0x59FFFFFF)))
          ..something(draws(const Color(0x8C000000))),
      );
    }
  });

  testWidgets('keeps a line that marks something', (tester) async {
    await show(
      tester,
      FilledButton(
        style: FilledButton.styleFrom(side: const BorderSide(width: 3)),
        onPressed: () {},
        child: const Text('Go'),
      ),
    );
    expect(
      tester.renderObject(find.byType(FilledButton)),
      isNot(paints..something(draws(const Color(0x59FFFFFF)))),
    );
  });

  test('is itself again after a change', () {
    const border = RaisedBorder(isSunken: true);
    expect(border.copyWith(), border);
    expect(const RaisedBorder(), isNot(border));
  });
}
