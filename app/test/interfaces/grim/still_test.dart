import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/grim/parts.dart';
import 'package:null9/interfaces/grim/still.dart';

class _Dot extends CustomPainter {
  _Dot(this.colour) : super(repaint: colour);

  final ValueNotifier<Color> colour;
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    canvas.drawRect(Offset.zero & size, Paint()..color = colour.value);
  }

  @override
  bool shouldRepaint(_Dot old) => false;
}

void main() {
  late ValueNotifier<Color> colour;
  late _Dot dot;

  setUp(() => dot = _Dot(colour = ValueNotifier(Colors.red)));

  RenderStill still(WidgetTester tester) =>
      tester.renderObject(find.byType(Still));

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    Center(
      child: RepaintBoundary(
        key: const Key('all'),
        child: SizedBox.square(dimension: 40, child: Still(child: child)),
      ),
    ),
  );

  Future<void> looks(Color colour) => expectLater(
    find.byKey(const Key('all')),
    matchesReferenceImage(_square(colour)),
  );

  testWidgets('Becomes a picture once it is still, and looks the same', (
    tester,
  ) async {
    await show(tester, CustomPaint(painter: dot));
    expect(still(tester).isPicture, isFalse);
    await tester.pump(RenderStill.patience);
    expect(still(tester).isPicture, isTrue);
    expect(dot.paints, 1);
    await looks(Colors.red);
  });

  testWidgets('Shows a change at once', (tester) async {
    await show(tester, CustomPaint(painter: dot));
    await tester.pump(RenderStill.patience);
    for (final next in [Colors.blue, Colors.green]) {
      colour.value = next;
      await tester.pump();
      expect(still(tester).isPicture, isFalse);
      await looks(next);
      await tester.pump(RenderStill.patience);
      await looks(next);
    }
  });

  testWidgets('Never shows an old picture when both come together', (
    tester,
  ) async {
    await show(tester, CustomPaint(painter: dot));
    // The picture is taken, but no frame has shown it yet.
    tester.binding.scheduleFrameCallback((_) => colour.value = Colors.blue);
    await tester.pump(RenderStill.patience);
    await looks(Colors.blue);
    colour.value = Colors.green;
    await tester.pump();
    await looks(Colors.green);
  });

  testWidgets('Leaves alone what has a layer of its own', (tester) async {
    await show(tester, RepaintBoundary(child: CustomPaint(painter: dot)));
    await tester.pump(RenderStill.patience);
    expect(still(tester).isPicture, isFalse);
    colour.value = Colors.blue;
    await tester.pump();
    await looks(Colors.blue);
  });

  test('A computer that draws slowly gets fewer movements', () {
    int rate(int ms) => EngineClock.rateFor(Duration(milliseconds: ms));
    expect(rate(0), 20);
    expect(rate(8), 20);
    expect(rate(20), 10);
    expect(rate(100), 2);
    expect(rate(5000), 1);
  });
}

ui.Image _square(Color colour) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
      .drawRect(const Rect.fromLTWH(0, 0, 40, 40), Paint()..color = colour);
  return recorder.endRecording().toImageSync(40, 40);
}
