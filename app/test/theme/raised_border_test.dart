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

  testWidgets('leaves a button on the channel list readable', (tester) async {
    final arctic = Look.readyMade.firstWhere((l) => l.name == 'Arctic day');
    final palette = Palette.of(arctic.copyWith(corners: Corners.raised));
    await tester.pumpWidget(
      MaterialApp(
        theme: palette.theme,
        home: Material(
          color: palette.list,
          child: Center(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.listText,
              ),
              onPressed: () {},
              child: const Text('Stop'),
            ),
          ),
        ),
      ),
    );
    final fill = tester
        .widget<Material>(
          find.descendant(
            of: find.byType(OutlinedButton),
            matching: find.byType(Material),
          ),
        )
        .color!;
    expect(
      contrast(palette.listText, Color.alphaBlend(fill, palette.list)),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('is itself again after a change', () {
    const border = RaisedBorder(isSunken: true);
    expect(border.copyWith(), border);
    expect(const RaisedBorder(), isNot(border));
  });
}
