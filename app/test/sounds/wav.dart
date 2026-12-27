import 'dart:math';
import 'dart:typed_data';

/// Builds a WAV file with a tone of 440 Hz.
Uint8List wav({
  double seconds = 0.2,
  int rate = 48000,
  int channels = 1,
  int bits = 16,
  bool isFloat = false,
  bool isExtensible = false,
  double loudness = 0.5,
  int? claimedSize,
}) {
  final frames = (seconds * rate).round();
  final width = bits ~/ 8;
  final data = ByteData(frames * channels * width);
  for (var i = 0; i < frames; i++) {
    final value = sin(2 * pi * 440 * i / rate) * loudness;
    for (var channel = 0; channel < channels; channel++) {
      final at = (i * channels + channel) * width;
      switch (bits) {
        case 8:
          data.setUint8(at, (value * 127).round() + 128);
        case 16:
          data.setInt16(at, (value * 32767).round(), Endian.little);
        case 24:
          final whole = (value * 8388607).round();
          data
            ..setUint8(at, whole & 0xff)
            ..setUint8(at + 1, whole >> 8 & 0xff)
            ..setUint8(at + 2, whole >> 16 & 0xff);
        case 32 when isFloat:
          data.setFloat32(at, value, Endian.little);
        case 32:
          data.setInt32(at, (value * 2147483647).round(), Endian.little);
      }
    }
  }
  final tag = isFloat ? 3 : 1;
  final format = ByteData(isExtensible ? 40 : 16)
    ..setUint16(0, isExtensible ? 0xfffe : tag, Endian.little)
    ..setUint16(2, channels, Endian.little)
    ..setUint32(4, rate, Endian.little)
    ..setUint32(8, rate * channels * width, Endian.little)
    ..setUint16(12, channels * width, Endian.little)
    ..setUint16(14, bits, Endian.little);
  if (isExtensible) format.setUint16(24, tag, Endian.little);
  Uint8List size(int value) =>
      Uint8List(4)..buffer.asByteData().setUint32(0, value, Endian.little);
  final out = BytesBuilder()
    ..add('RIFF'.codeUnits)
    ..add(size(claimedSize ?? data.lengthInBytes + 60))
    ..add('WAVE'.codeUnits)
    // Programs add these for the name of the song and so on. An odd one is padded.
    ..add('LIST'.codeUnits)
    ..add(size(3))
    ..add([1, 2, 3, 0])
    ..add('fmt '.codeUnits)
    ..add(size(format.lengthInBytes))
    ..add(format.buffer.asUint8List())
    ..add('data'.codeUnits)
    ..add(size(claimedSize ?? data.lengthInBytes))
    ..add(data.buffer.asUint8List());
  return out.takeBytes();
}
