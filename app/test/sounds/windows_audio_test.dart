@TestOn('windows')
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/sounds/windows_audio.dart';

/// Build machines have no speaker, so there this only shows that Windows takes the calls.
void main() {
  for (final speaker in [null, 'an unplugged speaker']) {
    test('plays on the speaker $speaker, or says that there is none', () {
      final tone = Tone.mute.samples(ToneStyle.original);
      final took = Stopwatch()..start();
      try {
        playOnWindows(tone, toneRate, speaker, () => false);
        expect(took.elapsedMilliseconds, greaterThan(100));
      } on StateError catch (error) {
        expect(error.message, 'no sound');
      }
    });

    test('streams to the speaker $speaker, or says that there is none', () {
      final tone = Tone.mute.samples(ToneStyle.original);
      const longest = toneRate ~/ 20;
      var at = 0;
      var pieces = 0;
      Int16List? next() {
        if (at >= tone.length) return null;
        final start = at;
        at = min(at + longest, tone.length);
        pieces++;
        return Int16List.sublistView(tone, start, at);
      }

      try {
        final isWhole = streamToWindows(
          next,
          longest,
          toneRate,
          speaker,
          () => false,
        );
        expect(isWhole, isTrue);
        expect(pieces, (tone.length / longest).ceil());
      } on StateError catch (error) {
        expect(error.message, 'no sound');
      }
    });
  }
}
