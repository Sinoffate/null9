import 'dart:math';
import 'dart:typed_data';

/// How loud a piece of 16-bit sound is at its loudest, from 0 to 1.
double loudness(Uint8List sound) {
  final samples = ByteData.sublistView(sound);
  var loudest = 0;
  for (var i = 0; i + 1 < samples.lengthInBytes; i += 2) {
    loudest = max(loudest, samples.getInt16(i, Endian.little).abs());
  }
  return loudest / 32768;
}
