import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/loudness.dart';

Uint8List _sound(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (final (i, sample) in samples.indexed) {
    data.setInt16(i * 2, sample, Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  test('is the loudest moment, from 0 to 1', () {
    expect(loudness(_sound([0, 0])), 0);
    expect(loudness(_sound([0, 16384, 100])), 0.5);
    expect(loudness(_sound([5, -32768])), 1);
  });

  test('no sound is silent', () => expect(loudness(Uint8List(0)), 0));

  test('reads sound that starts anywhere in a larger buffer', () {
    final data = Uint8List.fromList([
      9,
      ..._sound([-16384]),
    ]);
    expect(loudness(Uint8List.sublistView(data, 1)), 0.5);
  });
}
