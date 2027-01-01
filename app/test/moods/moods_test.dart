import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/moods/moods.dart';
import 'package:null9/sounds/tones.dart';

void main() {
  final made = {for (final mood in Mood.values) mood: mood.make()};

  /// How loud a part is, as a root mean square, where 1 is the most there can be.
  double loudness(List<int> part) {
    var sum = 0.0;
    for (final sample in part) {
      sum += sample * sample;
    }
    return sqrt(sum / part.length) / 32768;
  }

  for (final mood in Mood.values) {
    final samples = made[mood]!;

    test('${mood.name} is long enough not to sound like a loop', () {
      expect(samples.length / toneRate, inInclusiveRange(30, 60));
    });

    test('${mood.name} goes on from its end to its start without a click', () {
      // The steps around the seam are no larger than those that it has anyway nearby.
      int step(int i) =>
          (samples[(i + 1) % samples.length] - samples[i % samples.length])
              .abs();
      final seam = samples.length - 1;
      final around = [for (var i = seam - 3; i <= seam + 3; i++) step(i)];
      final usual = [
        for (var i = 4; i < 2000; i++) ...[step(seam - i), step(seam + i)],
      ];
      expect(around.reduce(max), lessThanOrEqualTo(usual.reduce(max)));
    });

    test('${mood.name} is as loud around the seam as elsewhere', () {
      const part = toneRate ~/ 2;
      final parts = [
        for (var at = 0; at + part <= samples.length; at += part)
          loudness(samples.sublist(at, at + part)),
      ];
      final around = loudness([
        ...samples.sublist(samples.length - part ~/ 2),
        ...samples.sublist(0, part ~/ 2),
      ]);
      expect(
        around,
        inInclusiveRange(parts.reduce(min) * 0.8, parts.reduce(max) * 1.25),
      );
    });

    test('${mood.name} stays behind voices, and never clips', () {
      expect(loudness(samples), inInclusiveRange(0.03, 0.07));
      expect(
        samples.map((sample) => sample.abs()).reduce(max),
        lessThan(32767 * 0.7),
      );
    });

    test('${mood.name} has no offset, which would click when it starts', () {
      final sum = samples.fold<int>(0, (sum, sample) => sum + sample);
      expect((sum / samples.length).abs(), lessThan(30));
    });

    test('${mood.name} is the same each time', () {
      expect(mood.make(), samples);
    });
  }

  test('a mood is found by the name that a server sends', () {
    expect(Mood.named('rain'), Mood.rain);
    // A newer server may know more of them.
    expect(Mood.named('beach'), isNull);
    expect(Mood.named(null), isNull);
  });
}
