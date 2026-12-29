import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/tone_settings.dart';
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

  final all = [
    for (final style in ToneStyle.values)
      for (final tone in Tone.values) (tone, style),
  ];

  test('is short, quiet, and begins and ends without a click', () {
    for (final (tone, style) in all) {
      // At the usual volume.
      final samples = [for (final x in tone.samples(style)) x ~/ 2];
      expect(samples.length / toneRate, inInclusiveRange(0.1, 0.6));
      expect(
        samples.map((sample) => sample.abs()).reduce((a, b) => a > b ? a : b),
        inInclusiveRange(2000, 10000),
      );
      expect(samples.first.abs(), lessThan(200));
      expect(samples.last.abs(), lessThan(200));
    }
  });

  test('closing falls and opening rises', () {
    for (final (tone, style) in all) {
      if (ToneSettings.joining.single.contains(tone)) continue;
      final rises = tone == Tone.unmute || tone == Tone.undeafen;
      final samples = tone.samples(style);
      final first = pitch(samples.take(samples.length ~/ 3));
      final last = pitch(samples.skip(samples.length * 2 ~/ 3));
      expect(last > first, rises, reason: '$tone $style');
    }
  });

  test('the sound of a recording is three equal notes, and like no other', () {
    final samples = recordingSound();
    final third = samples.length ~/ 3;
    for (var note = 0; note < 3; note++) {
      expect(pitch(samples.skip(note * third).take(third)), closeTo(880, 20));
    }
    expect(samples.reduce(max), inInclusiveRange(5000, 10000));
    expect([
      for (final (tone, style) in all) tone.samples(style).join(','),
    ], isNot(contains(samples.join(','))));
  });

  test('no two are the same', () {
    final sounds = {
      for (final (tone, style) in all) tone.samples(style).join(','),
    };
    expect(sounds, hasLength(all.length));
  });
}
