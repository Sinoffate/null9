import 'dart:math';
import 'dart:typed_data';

/// Zero crossings of the filter on each side.
const _reach = 16;

/// Changes the samples a second of [sound] with a windowed sinc filter, as the soundboard
/// does in packages/soundboard/rust/src/sound.rs.
Int16List resample(Int16List sound, {required int from, required int to}) {
  if (from == to) return Int16List.fromList(sound);
  if (from <= 0) throw ArgumentError.value(from, 'from');
  final shared = from.gcd(to);
  // Sample i of the result lies at i * step / phases in the sound.
  final step = from ~/ shared;
  final phases = to ~/ shared;
  // Above half of the lower rate there would be false tones. It starts a little below,
  // because the filter is not perfectly steep.
  final cutoff = min(1, to / from) * 0.95;
  final reach = (_reach / cutoff).ceil();
  final width = 2 * reach;

  // The same few filters come back again and again.
  final filters = Float64List(phases * width);
  for (var phase = 0; phase < phases; phase++) {
    for (var i = 0; i < width; i++) {
      final away = i - reach + 1 - phase / phases;
      filters[phase * width + i] = _filter(away * cutoff) * cutoff;
    }
  }

  final result = Int16List(sound.length * phases ~/ step);
  for (var i = 0; i < result.length; i++) {
    final place = i * step;
    final first = place ~/ phases - reach + 1;
    final filter = place % phases * width;
    var sum = 0.0;
    for (var j = max(0, -first); j < width; j++) {
      if (first + j >= sound.length) break;
      sum += sound[first + j] * filters[filter + j];
    }
    result[i] = sum.round().clamp(-32768, 32767);
  }
  return result;
}

double _filter(double x) {
  if (x.abs() < 1e-9) return 1;
  if (x.abs() >= _reach) return 0;
  final window = 0.5 + 0.5 * cos(pi * x / _reach);
  return sin(pi * x) / (pi * x) * window;
}
