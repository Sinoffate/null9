import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/tone_settings.dart';
import 'package:null9/sounds/tones.dart';

void main() {
  /// The strongest frequency, in hertz. Counting waves would also count overtones.
  double pitch(List<int> samples) {
    var strongest = 0.0;
    var most = 0.0;
    for (var hertz = 200.0; hertz < 1800; hertz += 10) {
      var x = 0.0;
      var y = 0.0;
      for (final (i, sample) in samples.indexed) {
        final angle = 2 * pi * hertz * i / toneRate;
        x += sample * cos(angle);
        y += sample * sin(angle);
      }
      if (x * x + y * y > most) {
        most = x * x + y * y;
        strongest = hertz;
      }
    }
    return strongest;
  }

  final all = [
    for (final style in ToneStyle.values)
      for (final tone in Tone.values) (tone, style),
  ];

  test('is short, quiet, and begins and ends without a click', () {
    for (final (tone, style) in all) {
      // At the usual volume.
      final samples = [for (final x in tone.samples(style)) x ~/ 2];
      expect(samples.length / toneRate, inInclusiveRange(0.1, 1));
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
      // Nothing closes or opens with these.
      if (const {Tone.stillThere, Tone.hand, Tone.knock}.contains(tone)) {
        continue;
      }
      if (ToneSettings.joining.single.contains(tone)) continue;
      if (ToneSettings.ready.single.contains(tone)) continue;
      if (ToneSettings.timer.single.contains(tone)) continue;
      final rises = const {
        Tone.unmute,
        Tone.undeafen,
        Tone.counted,
      }.contains(tone);
      final samples = tone.samples(style);
      final first = pitch(samples.sublist(0, toneRate ~/ 20));
      final last = pitch(samples.sublist(samples.length * 2 ~/ 3));
      expect(last > first, rises, reason: '$tone $style');
    }
  });

  test('the sound of a recording is three equal notes, and like no other', () {
    final samples = recordingSound();
    final spacing = (ToneStyle.original.spacing * toneRate).round();
    for (var note = 0; note < 3; note++) {
      final start = samples.skip(note * spacing).take(spacing).toList();
      expect(pitch(start), closeTo(880, 20));
    }
    expect([
      for (final (tone, style) in all) tone.samples(style).join(','),
    ], isNot(contains(samples.join(','))));
  });

  test('none is much louder than another of its style', () {
    double loudness(List<int> samples) {
      const moment = toneRate ~/ 20;
      var most = 0.0;
      for (var at = 0; at + moment <= samples.length; at += moment ~/ 10) {
        var sum = 0.0;
        for (final sample in samples.skip(at).take(moment)) {
          sum += sample * sample;
        }
        most = max(most, sqrt(sum / moment) / 32767);
      }
      return most;
    }

    for (final (tone, style) in all) {
      expect(
        loudness(tone.samples(style)),
        closeTo(style.loudness, 0.01),
        reason: '$tone $style',
      );
    }
  });

  test('ends in silence, and makes the same sound each time', () {
    for (final (tone, style) in all) {
      final samples = tone.samples(style);
      final end = samples.skip(samples.length - toneRate ~/ 100);
      expect(end.every((sample) => sample.abs() < 40), isTrue);
      expect(tone.samples(style), same(samples));
      expect(() => samples[0] = 1, throwsUnsupportedError);
    }
  });

  test('no two are the same', () {
    final sounds = {
      for (final (tone, style) in all) tone.samples(style).join(','),
    };
    expect(sounds, hasLength(all.length));
  });
}
