import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/sounds/wav_reader.dart';

import 'wav.dart';

void main() {
  int loudest(Int16List samples) => samples.fold(0, (a, b) => max(a, b.abs()));

  for (final (name, file) in [
    ('8 bits', wav(bits: 8)),
    ('16 bits', wav()),
    ('24 bits', wav(bits: 24)),
    ('32 bits', wav(bits: 32)),
    ('floating point', wav(bits: 32, isFloat: true)),
    ('the extensible kind', wav(bits: 24, isExtensible: true)),
    ('stereo', wav(channels: 2)),
    ('44.1 kHz', wav(rate: 44100)),
    ('8 kHz', wav(rate: 8000)),
    ('96 kHz', wav(rate: 96000)),
  ]) {
    test('reads $name', () {
      final samples = readWav(file);
      expect(samples.length / toneRate, closeTo(0.2, 0.001));
      expect(loudest(samples), closeTo(16384, 500));
      var rises = 0;
      for (var i = 1; i < samples.length; i++) {
        if (samples[i - 1] < 0 && samples[i] >= 0) rises++;
      }
      expect(rises / 0.2, closeTo(440, 6));
    });
  }

  Matcher refuses(String message) => throwsA(
    isA<SoundProblem>().having((p) => p.message, 'message', contains(message)),
  );

  test('refuses a long file, whatever size it claims', () {
    expect(readWav(wav(seconds: 3)), hasLength(3 * toneRate));
    expect(() => readWav(wav(seconds: 3.1)), refuses('longer than 3 seconds'));
    expect(
      () => readWav(wav(seconds: 3.1, rate: 8000, claimedSize: 10)),
      isNot(throwsA(isA<RangeError>())),
    );
  });

  test('a claim of more than there is changes nothing', () {
    expect(
      readWav(wav(claimedSize: 0xffffffff)).length / toneRate,
      closeTo(0.2, 0.001),
    );
  });

  test('refuses a silent file', () {
    expect(() => readWav(wav(loudness: 0.001)), refuses('almost silent'));
  });

  test('refuses what is no WAV file', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List(100),
      Uint8List.fromList('ID3 an mp3 file with some more text'.codeUnits),
    ]) {
      expect(() => readWav(bytes), refuses('WAV'));
    }
  });

  test('damaged files are refused, never anything worse', () {
    final random = Random(9);
    final good = wav(channels: 2, bits: 24, isExtensible: true, seconds: 0.01);
    for (var i = 0; i < 20000; i++) {
      final bad = Uint8List.fromList(
        good.sublist(0, random.nextInt(good.length) + 1),
      );
      for (var j = 0; j < 4; j++) {
        bad[random.nextInt(min(bad.length, 90))] = random.nextInt(256);
      }
      try {
        expect(readWav(bad).length, lessThanOrEqualTo(3 * toneRate));
      } on SoundProblem {
        // As it should be.
      }
    }
  });

  test('floating point that is no number is silence', () {
    final file = wav(bits: 32, isFloat: true);
    ByteData.sublistView(file)
      ..setFloat32(file.length - 4, double.nan, Endian.little)
      ..setFloat32(file.length - 8, double.infinity, Endian.little);
    expect(readWav(file).last, 0);
  });
}
