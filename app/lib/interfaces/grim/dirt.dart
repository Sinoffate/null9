import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Rust, soot and grain, in one square picture that repeats. It is made once, away from the
/// thread that draws.
class Dirt extends ValueNotifier<ui.Image?> {
  Dirt._() : super(null);

  static final one = Dirt._();
  static const side = 1024;

  Future<void>? _making;

  Future<void> make() => _making ??= _make();

  Future<void> _make() async {
    final pixels = await compute(_paint, side);
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      side,
      side,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    value = await done.future;
  }
}

/// Smooth noise from 0 to 1 that fits together at the edges, with [across] and [down] hills
/// in its largest layer.
Float32List _noise(int side, int across, int down, int layers, Random random) {
  final all = Float32List(side * side);
  var strength = 0.5;
  for (var layer = 0; layer < layers; layer++) {
    final wide = across << layer, high = down << layer;
    final hills = Float32List(wide * high);
    for (var n = 0; n < hills.length; n++) {
      hills[n] = random.nextDouble();
    }
    double smooth(double x) => x * x * (3 - 2 * x);
    for (var y = 0; y < side; y++) {
      final v = y * high / side;
      final top = v.floor(), below = (top + 1) % high;
      final t = smooth(v - top);
      for (var x = 0; x < side; x++) {
        final u = x * wide / side;
        final left = u.floor(), right = (left + 1) % wide;
        final s = smooth(u - left);
        final upper =
            hills[top * wide + left] * (1 - s) + hills[top * wide + right] * s;
        final lower =
            hills[below * wide + left] * (1 - s) +
            hills[below * wide + right] * s;
        all[y * side + x] += (upper * (1 - t) + lower * t) * strength;
      }
    }
    strength /= 2;
  }
  return all;
}

Uint8List _paint(int side) {
  final random = Random(9);
  final rust = _noise(side, 12, 18, 5, random);
  final soot = _noise(side, 20, 10, 4, random);
  final pixels = Uint8List(side * side * 4);
  for (var n = 0; n < side * side; n++) {
    final rusty = ((rust[n] - 0.5) * 4).clamp(0.0, 0.6);
    final sooty = ((soot[n] - 0.46) * 4).clamp(0.0, 0.7);
    final grain = random.nextDouble() * 0.18;
    final dark = 1 - (1 - sooty) * (1 - grain);
    // The soot lies on the rust. The colours count as many times as they cover.
    final cover = rusty * (1 - dark);
    pixels[n * 4] = (cover * 100).round();
    pixels[n * 4 + 1] = (cover * 42).round();
    pixels[n * 4 + 2] = (cover * 14).round();
    pixels[n * 4 + 3] = ((cover + dark) * 255).round().clamp(0, 255);
  }
  return pixels;
}
