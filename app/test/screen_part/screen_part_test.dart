import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/screen_part.dart';
import 'package:null9/screen_part/screen_part_words.dart';

const _wide = (width: 3440, height: 1440);
const _usual = (width: 1920, height: 1080);

List<int> _numbers(ScreenPart part) => [
  part.left,
  part.top,
  part.width,
  part.height,
];

void main() {
  test('starts in the middle with half the dots of an ordinary screen', () {
    final part = ScreenPart.middle(_usual);
    expect(part.width / part.height, closeTo(16 / 9, 0.01));
    expect(part.width * part.height / (1920 * 1080), closeTo(0.5, 0.01));
    expect(part.left + part.right, closeTo(1920, 4));
    expect(part.top + part.bottom, closeTo(1080, 4));
    final onWide = ScreenPart.middle(_wide);
    expect(onWide.width / onWide.height, closeTo(16 / 9, 0.01));
  });

  test('has ready-made halves', () {
    expect(_numbers(ScreenPart.leftHalf(_wide)), [0, 0, 1720, 1440]);
    expect(_numbers(ScreenPart.rightHalf(_wide)), [1720, 0, 1720, 1440]);
  });

  test('always fits into the screen with even numbers', () {
    for (final of in [
      _usual,
      _wide,
      (width: 1367, height: 769),
      (width: 1081, height: 1921),
      (width: 200, height: 101),
    ]) {
      final parts = [
        ScreenPart.middle(of),
        ScreenPart.leftHalf(of),
        ScreenPart.rightHalf(of),
        for (final x in [-500.0, 3.0, 901.3, 5000.0])
          for (final y in [-500.0, 7.0, 433.9, 5000.0]) ...[
            ScreenPart.between(x, y, 333, 77, of: of),
            ScreenPart.middle(of).moved(x, y),
            ScreenPart.middle(of).stretched(left: x, bottom: y),
            ScreenPart.middle(of).stretched(right: x, top: y),
          ],
      ];
      for (final part in parts) {
        expect(
          _numbers(part).every((number) => number.isEven && number >= 0),
          isTrue,
          reason: '$part',
        );
        expect(part.right, lessThanOrEqualTo(of.width), reason: '$part');
        expect(part.bottom, lessThanOrEqualTo(of.height), reason: '$part');
        final least = ScreenPart.leastOf(of);
        expect(part.width, greaterThanOrEqualTo(least.width));
        expect(part.height, greaterThanOrEqualTo(least.height));
      }
    }
  });

  test('keeps its size when it moves against the edge', () {
    final part = ScreenPart.between(100, 100, 900, 600, of: _usual);
    expect(_numbers(part.moved(-500, 0)), [0, 100, 800, 500]);
    expect(_numbers(part.moved(5000, 5000)), [1120, 580, 800, 500]);
  });

  test('pulls only the edges that it should', () {
    final part = ScreenPart.between(100, 100, 900, 600, of: _usual);
    expect(_numbers(part.stretched(left: 50)), [150, 100, 750, 500]);
    expect(_numbers(part.stretched(right: -5000)), [100, 100, 256, 500]);
    expect(_numbers(part.stretched(left: 5000)), [644, 100, 256, 500]);
    expect(_numbers(part.stretched(top: -5000)), [100, 0, 800, 600]);
  });

  test('is drawn from any corner', () {
    expect(_numbers(ScreenPart.between(900, 600, 100, 100, of: _usual)), [
      100,
      100,
      800,
      500,
    ]);
  });

  test('reads only what changed', () {
    final part = ScreenPart.between(200, 190, 1160, 730, of: _usual);
    expect(
      partInWords(part),
      '960 by 540, 200 from the left, 190 from the top',
    );
    expect(changeInWords(part, part.moved(10, 0)), '210 from the left');
    expect(changeInWords(part, part.stretched(bottom: 10)), '960 by 550');
    expect(changeInWords(part, part), 'It goes no further');
  });
}
