import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/tones.dart';

void main() {
  /// Counts how often the wave crosses zero, which grows with the pitch.
  double pitch(Iterable<int> samples) {
    var crossings = 0;
    int? last;
    for (final sample in samples) {
      if (sample == 0) continue;
      if (last != null && last.isNegative != sample.isNegative) crossings++;
      last = sample;
    }
    return crossings / 2 / (samples.length / toneRate);
  }

  test('is short, quiet, and begins and ends without a click', () {
    for (final tone in Tone.values) {
      final samples = tone.samples;
      expect(samples.length / toneRate, inInclusiveRange(0.1, 0.4));
      expect(
        samples.map((sample) => sample.abs()).reduce((a, b) => a > b ? a : b),
        inInclusiveRange(2000, 10000),
      );
      expect(samples.first.abs(), lessThan(200));
      expect(samples.last.abs(), lessThan(200));
    }
  });

  test('closing falls and opening rises', () {
    for (final (tone, rises) in [
      (Tone.mute, false),
      (Tone.unmute, true),
      (Tone.deafen, false),
      (Tone.undeafen, true),
    ]) {
      final samples = tone.samples;
      final first = pitch(samples.take(samples.length ~/ 3));
      final last = pitch(samples.skip(samples.length * 2 ~/ 3));
      expect(last > first, rises, reason: tone.name);
    }
  });

  test('no two are the same', () {
    final all = {for (final tone in Tone.values) tone.samples.join(',')};
    expect(all, hasLength(Tone.values.length));
  });
}
