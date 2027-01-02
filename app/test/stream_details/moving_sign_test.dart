import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/stream_details/moving_sign.dart';

void main() {
  Future<void> show(WidgetTester tester, {required bool isMoving}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MovingSign(
              isMoving: isMoving,
              colour: const Color(0xFF000000),
              child: const Text('24 ms'),
            ),
          ),
        ),
      );
  final sign = find.text('Changing networks');
  final ping = find.text('24 ms');

  testWidgets('takes the place of the ping after half a second', (
    tester,
  ) async {
    await show(tester, isMoving: true);
    await tester.pump(const Duration(milliseconds: 499));
    expect(ping, findsOneWidget);
    expect(sign, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sign, findsOneWidget);
    expect(ping, findsNothing);
    await show(tester, isMoving: false);
    expect(ping, findsOneWidget);
  });

  testWidgets('shows nothing of a quick move', (tester) async {
    await show(tester, isMoving: true);
    await tester.pump(const Duration(milliseconds: 300));
    await show(tester, isMoving: false);
    await tester.pump(const Duration(seconds: 1));
    expect(sign, findsNothing);
  });
}
