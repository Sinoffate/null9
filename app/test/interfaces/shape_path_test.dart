import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/shape_path.dart';

void main() {
  test('Lines and curves reach the points that they name', () {
    expect(
      shapePath('M10 20 H30 V50 L10,50 Z').getBounds(),
      const Rect.fromLTRB(10, 20, 30, 50),
    );
    final wave = shapePath('M0 0 Q10 20 20 0 T40 0');
    expect(wave.computeMetrics().single.getTangentForOffset(1e9), isNotNull);
    expect(wave.contains(const Offset(10, 5)), isTrue);
    expect(wave.contains(const Offset(30, -5)), isTrue);
  });

  test('An arc goes the way that its flags say', () {
    final over = shapePath('M0 10 A10 10 0 0 1 20 10 Z');
    expect(over.contains(const Offset(10, 3)), isTrue);
    expect(over.contains(const Offset(10, 17)), isFalse);
    final under = shapePath('M0 10 A10 10 0 0 0 20 10 Z');
    expect(under.contains(const Offset(10, 17)), isTrue);
  });

  test('What it does not know is an error, not a wrong shape', () {
    expect(() => shapePath('M0 0 l10 10'), throwsA(anything));
  });
}
