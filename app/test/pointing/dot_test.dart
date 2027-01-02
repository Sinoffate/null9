import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/pointing.dart';
import 'package:null9/pointing/dot_over.dart';
import 'package:null9/pointing/dot_painter.dart';
import 'package:null9/pointing/screen_dot.dart';

void main() {
  const picture = Rect.fromLTWH(100, 50, 1600, 900);

  test('the name stands below the dot, and never outside the picture', () {
    const size = Size(60, 24);
    Rect at(double x, double y) =>
        DotPainter.nameAt(Offset(x, y), size, picture);
    expect(at(500, 500).topLeft, const Offset(514, 518));
    expect(at(1690, 500).topRight, const Offset(1676, 518));
    expect(at(500, 940).bottomLeft, const Offset(514, 922));
    final corner = at(1690, 940);
    expect(corner.bottomRight, const Offset(1676, 922));
  });

  /// The dot over a picture of 1600 by 900 in a square.
  Future<DotOnShare> show(
    WidgetTester tester, {
    bool isStill = false,
    Rect? area = PointedDot.everything,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dot = DotOnShare();
    addTearDown(dot.clear);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: isStill),
          child: DotOver(
            dot: dot,
            name: 'Tess',
            area: area,
            child: const Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Texture(textureId: 1),
              ),
            ),
          ),
        ),
      ),
    );
    return dot;
  }

  final layer = find.descendant(
    of: find.byType(DotOver),
    matching: find.byType(CustomPaint),
  );

  testWidgets('it lies on the picture and not on the black beside it', (
    tester,
  ) async {
    final dot = await show(tester);
    expect(layer, isNot(paints..circle()));
    dot.show(const PointedDot(0.5, 0));
    await tester.pump();
    // The picture is 225 high and begins 87.5 from the top.
    expect(layer, paints..circle(x: 200, y: 87.5, radius: 17));
    dot.show(const PointedDot(1, 1, isPressed: true));
    await tester.pump();
    expect(layer, paints..circle(x: 400, y: 312.5, radius: 28));
    // The next place does not take the large ring away.
    dot.show(const PointedDot(0, 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(layer, paints..circle(x: 0, y: 312.5, radius: 28));
    await tester.pump(const Duration(milliseconds: 400));
    expect(layer, paints..circle(x: 0, y: 312.5, radius: 17));
  });

  testWidgets('it lies inside the part that viewers see', (tester) async {
    final dot = await show(tester, area: const Rect.fromLTRB(0.5, 0, 1, 0.5));
    dot.show(const PointedDot(0.5, 1));
    await tester.pump();
    expect(layer, paints..circle(x: 300, y: 200, radius: 17));
  });

  testWidgets('it is not there while nobody knows the place', (tester) async {
    final dot = await show(tester, area: null);
    dot.show(const PointedDot(0.5, 1));
    await tester.pump();
    expect(layer, isNot(paints..circle()));
  });

  for (final isStill in [false, true]) {
    testWidgets('it is gone after 3 seconds, without motion: $isStill', (
      tester,
    ) async {
      final dot = await show(tester, isStill: isStill);
      dot.show(const PointedDot(0.5, 0.5));
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 250));
      final fades = paints..something((method, _) => method == #saveLayer);
      expect(layer, isStill ? isNot(fades) : fades);
      expect(layer, paints..circle());
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(layer, isNot(paints..circle()));
    });
  }

  testWidgets('the real screen gets the place, and says if it can not', (
    tester,
  ) async {
    const channel = MethodChannel('null9/screen_dot');
    final calls = <MethodCall>[];
    Object? answer = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return answer;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final dot = ScreenDot();
    const where = PointedDot(0.25, 0.5, isPressed: true);
    expect(await dot.show((id: 1, isWindow: false), where, 'Tess'), isTrue);
    expect(calls.single.arguments, {
      'id': 1,
      'isWindow': false,
      'x': 0.25,
      'y': 0.5,
      'isPressed': true,
      'name': 'Tess',
    });
    answer = false;
    expect(await dot.show((id: 1, isWindow: false), where, 'Tess'), isFalse);
  });
}
