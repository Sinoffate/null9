import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/moods/sound_loop.dart';

void main() {
  SoundLoop loop(List<int> samples, {double Function()? volume}) => SoundLoop(
    Int16List.fromList(samples),
    pieceLength: 4,
    volume: volume ?? () => 1,
    // Four samples for all the way, so one piece.
    fade: 4,
  );

  test('fades in, and then repeats without a gap', () {
    final sound = loop([1000, 1000, 1000, 1000, 1000, 2000]);
    expect(sound.next(), [250, 500, 750, 1000]);
    expect(sound.next(), [1000, 2000, 1000, 1000]);
    expect(sound.next(), [1000, 1000, 1000, 2000]);
  });

  test('goes to a new volume step by step', () {
    var volume = 1.0;
    final sound = loop([1000], volume: () => volume);
    sound.next();
    volume = 0.5;
    expect(sound.next(), [750, 500, 500, 500]);
    expect(sound.next(), [500, 500, 500, 500]);
  });

  test('ends once it has faded out', () {
    double? volume = 1.0;
    final sound = SoundLoop(
      Int16List.fromList([1000]),
      pieceLength: 2,
      volume: () => volume,
      fade: 4,
    );
    sound.next();
    sound.next();
    volume = null;
    expect(sound.next(), [750, 500]);
    expect(sound.next(), [250, 0]);
    expect(sound.next(), isNull);
  });
}
