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
    expect(() => shapePath('M0 0 S10 10 20 20'), throwsA(anything));
    expect(() => shapePath('M0 0 s10 10 20 20'), throwsA(anything));
  });

  test('Small letters go on from where the last one ended', () {
    void same(String small, String large) {
      final (one, other) = (shapePath(small), shapePath(large));
      expect(one.getBounds(), other.getBounds());
      final (oneLine, otherLine) = (
        one.computeMetrics().toList(),
        other.computeMetrics().toList(),
      );
      expect(oneLine.length, otherLine.length);
      for (final (n, line) in oneLine.indexed) {
        expect(line.length, closeTo(otherLine[n].length, 0.001));
      }
    }

    same('M10 20h20v30l-20 0z', 'M10 20H30V50L10 50Z');
    same('M10 20q5 10 20 0q5-10 20 0', 'M10 20Q15 30 30 20Q35 10 50 20');
    same('M10 20c0 10 20 10 20 0', 'M10 20C10 30 30 30 30 20');
    // After closing, it goes on from where the shape began.
    same('M10 20h20v30zl5 5', 'M10 20H30V50ZM10 20L15 25');
  });
}
