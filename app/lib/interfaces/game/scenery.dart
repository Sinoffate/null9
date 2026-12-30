import 'package:flutter/widgets.dart';

import 'game_colours.dart';

/// The sky, the mountains and the meadow where the party stands. It never changes, so
/// Flutter draws it once and keeps the picture.
class Scenery extends StatelessWidget {
  const Scenery({super.key, this.horizon = 0.57});

  /// Where the meadow begins, as a part of the height.
  final double horizon;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _SceneryPainter(horizon),
      isComplex: true,
      child: const SizedBox.expand(),
    ),
  );
}

class _SceneryPainter extends CustomPainter {
  const _SceneryPainter(this.horizon);

  final double horizon;

  /// It is drawn on this many squares, whatever the size of the window.
  static const _across = 180.0, _down = 70.0, _ground = 40.0;

  /// The top of the mountains: where each step begins, and how high it is.
  static const _ridge = [
    (0, 30), (8, 26), (14, 22), (20, 18), (26, 22), (32, 28), (40, 32), //
    (48, 28), (54, 24), (62, 20), (68, 26), (76, 32), (86, 30), (94, 24),
    (100, 18), (106, 14), (114, 20), (120, 26), (128, 30), (138, 26),
    (146, 22), (152, 26), (160, 30), (170, 34),
  ];
  static const _snow = [
    (20, 18, 6, 4), (20, 22, 2, 2), (106, 14, 8, 4), (106, 18, 4, 2), //
    (62, 20, 6, 2), (62, 22, 2, 2),
  ];
  static const _tufts = [
    (10, 50), (40, 60), (70, 48), (88, 64), (130, 48), (164, 62), //
    (150, 54), (24, 64), (110, 58),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // The sky and the meadow each fill their own part.
    final sky = size.height * horizon / _ground;
    final meadow = size.height * (1 - horizon) / (_down - _ground);
    double heightAt(num y) =>
        y <= _ground ? y * sky : _ground * sky + (y - _ground) * meadow;
    final paint = Paint()..isAntiAlias = false;
    void box(num x, num y, num width, num height, Color colour) =>
        canvas.drawRect(
          Rect.fromLTRB(
            x * size.width / _across,
            heightAt(y),
            (x + width) * size.width / _across,
            heightAt(y + height),
          ),
          paint..color = colour,
        );
    box(0, 0, _across, _down, GameColours.sky);
    box(0, 14, _across, 12, GameColours.highClouds);
    box(0, 26, _across, 10, GameColours.lowClouds);
    box(0, 34, _across, 8, GameColours.dusk);
    for (final (n, (x, top)) in _ridge.indexed) {
      final end = n + 1 < _ridge.length ? _ridge[n + 1].$1 : _across;
      box(x, top, end - x, 42 - top, GameColours.mountains);
    }
    for (final (x, y, width, height) in _snow) {
      box(x, y, width, height, GameColours.snow);
    }
    box(0, 40, _across, 30, GameColours.meadow);
    box(0, 40, _across, 2, GameColours.grass);
    box(60, 42, 90, 1, GameColours.grass);
    for (final (x, y) in _tufts) {
      box(x, y, 5, 1, GameColours.grass);
    }
  }

  @override
  bool shouldRepaint(_SceneryPainter old) => old.horizon != horizon;
}
