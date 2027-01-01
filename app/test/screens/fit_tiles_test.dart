import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/screens/watched_tiles.dart';

void main() {
  int columns(int count, double width, double height) =>
      fitTiles(count, Size(width, height), above: 40).columns;

  test('uses the shape of the room', () {
    expect(columns(1, 1100, 700), 1);
    expect(columns(2, 3000, 700), 2);
    expect(columns(2, 500, 900), 1);
    expect(columns(4, 1100, 750), 2);
    expect(columns(4, 3000, 600), 4);
  });

  test('every tile fits, unless it would be too small', () {
    for (final count in [1, 2, 3, 4]) {
      final fit = fitTiles(count, const Size(1100, 700), above: 40);
      final rows = (count / fit.columns).ceil();
      expect(fit.width * fit.columns, lessThanOrEqualTo(1100));
      expect(rows * (fit.width * 9 / 16 + 40), lessThanOrEqualTo(700));
    }
    expect(fitTiles(4, const Size(360, 300), above: 48).width, 360);
  });

  test('fifteen fit in a full window on a screen of 1920 by 1080', () {
    const room = Size(1240, 880);
    final fit = fitTiles(15, room, above: 40);
    expect(fit.columns, 4);
    expect(fit.width, greaterThanOrEqualTo(300));
    expect(4 * (fit.width * 9 / 16 + 40) + 3 * 12, lessThanOrEqualTo(880));
  });
}
