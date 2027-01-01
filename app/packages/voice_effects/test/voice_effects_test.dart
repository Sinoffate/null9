// The effects themselves are tested in rust/. This tests that Dart can use them.
import 'dart:ffi';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voice_effects/voice_effects.dart';

const _piece = 480;

void main() {
  final process = VoiceEffects.process
      .asFunction<void Function(Pointer<Float>, int)>();
  final sound = calloc<Float>(_piece);
  tearDownAll(() => calloc.free(sound));
  tearDown(() {
    VoiceEffects.endTest();
    VoiceEffects.use(null);
  });

  /// The loudest of the last piece, for a tone of 200 Hz at a level of 8000.
  double after(int pieces) {
    final samples = sound.asTypedList(_piece);
    for (var piece = 0; piece < pieces; piece++) {
      for (var i = 0; i < _piece; i++) {
        samples[i] = 8000 * sin(2 * pi * i / 240);
      }
      process(sound, _piece);
    }
    return samples.map((one) => one.abs()).reduce(max);
  }

  test('changes the voice with each effect, and stops', () {
    expect(VoiceEffects.status, EffectStatus.off);
    expect(after(1), closeTo(8000, 1));
    for (final effect in const [
      VoiceEffect.pitch(-12),
      VoiceEffect.pitch(4),
      VoiceEffect.radio,
      VoiceEffect.robotWithMelody,
      VoiceEffect.robotWithOneTone,
    ]) {
      VoiceEffects.use(effect);
      expect(VoiceEffects.status, EffectStatus.starting);
      after(20);
      expect(VoiceEffects.status, EffectStatus.on);
      final samples = sound.asTypedList(_piece);
      final difference = [
        for (var i = 0; i < _piece; i++)
          (samples[i] - 8000 * sin(2 * pi * i / 240)).abs(),
      ].reduce(max);
      expect(difference, greaterThan(500), reason: '$effect');
    }
    VoiceEffects.use(null);
    expect(VoiceEffects.status, EffectStatus.off);
    expect(after(20), closeTo(8000, 1));
  });

  test('knows when two effects are the same', () {
    // Not constants, which would be the same object.
    final steps = [4, 4, 7];
    final [a, b, c] = [for (final step in steps) VoiceEffect.pitch(step)];
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
    expect(VoiceEffect.radio, isNot(VoiceEffect.robotWithMelody));
  });

  test('keeps a test in memory while nothing comes out', () {
    VoiceEffects.use(VoiceEffect.robotWithMelody);
    VoiceEffects.startTest();
    expect(after(54), 0);
    expect(VoiceEffects.tested, const Duration(milliseconds: 500));
    final kept = VoiceEffects.endTest()!;
    expect(kept.rate, 48000);
    expect(kept.samples, hasLength(24000));
    expect(kept.samples.map((one) => one.abs()).reduce(max), greaterThan(5000));
    expect(VoiceEffects.endTest(), isNull);
    expect(after(1), greaterThan(1000));
  });

  test('is silent after a failure until the next choice', () {
    VoiceEffects.use(VoiceEffect.radio);
    // No microphone sounds like this.
    for (var i = 0; i < 100; i++) {
      process(sound, 441);
    }
    expect(VoiceEffects.status, EffectStatus.failed);
    expect(after(10), 0);
    VoiceEffects.use(null);
    expect(after(10), closeTo(8000, 1));
  });
}
