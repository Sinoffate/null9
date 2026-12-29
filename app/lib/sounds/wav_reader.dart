import 'dart:math';
import 'dart:typed_data';

import 'tones.dart';

/// Why a sound file can't be used, in words for the person.
class SoundProblem implements Exception {
  const SoundProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The longest file for a sound that only this person hears, in seconds.
const maxSoundSeconds = 3;

const _pcm = 1;
const _float = 3;
const _extensible = 0xfffe;

/// Reads a WAV file into one channel of 16-bit samples at [toneRate].
///
/// It reads only sound that is not compressed, so that a small file can't become a huge
/// one. The bytes come from a stranger, so nothing the file says about itself is trusted.
Int16List readWav(Uint8List bytes, {int maxSeconds = maxSoundSeconds}) {
  const notWav = SoundProblem('This is not a WAV file that Null9 can play.');
  final data = ByteData.sublistView(bytes);
  bool says(int at, String text) =>
      at + 4 <= bytes.length && String.fromCharCodes(bytes, at, at + 4) == text;
  if (!says(0, 'RIFF') || !says(8, 'WAVE')) throw notWav;

  int? format;
  Uint8List? sound;
  for (var at = 12; at + 8 <= bytes.length && sound == null;) {
    final start = at + 8;
    final size = data.getUint32(at + 4, Endian.little);
    final end = min(start + size, bytes.length);
    if (says(at, 'fmt ') && end - start >= 16) format = start;
    if (says(at, 'data')) sound = Uint8List.sublistView(bytes, start, end);
    // Parts begin at an even place.
    at = start + size + size % 2;
  }
  if (format == null || sound == null) throw notWav;

  var tag = data.getUint16(format, Endian.little);
  if (tag == _extensible && format + 26 <= bytes.length) {
    tag = data.getUint16(format + 24, Endian.little);
  }
  final channels = data.getUint16(format + 2, Endian.little);
  final rate = data.getUint32(format + 4, Endian.little);
  final bits = data.getUint16(format + 14, Endian.little);
  final samples = ByteData.sublistView(sound);
  final double Function(int at)? read = switch ((tag, bits)) {
    (_pcm, 8) => (at) => (samples.getUint8(at) - 128) / 128,
    (_pcm, 16) => (at) => samples.getInt16(at, Endian.little) / 32768,
    (_pcm, 24) =>
      (at) =>
          (samples.getUint8(at) |
              samples.getUint8(at + 1) << 8 |
              samples.getInt8(at + 2) << 16) /
          8388608,
    (_pcm, 32) => (at) => samples.getInt32(at, Endian.little) / 2147483648,
    (_float, 32) => (at) {
      final value = samples.getFloat32(at, Endian.little);
      return value.isFinite ? value : 0;
    },
    _ => null,
  };
  if (read == null ||
      channels < 1 ||
      channels > 8 ||
      rate < 8000 ||
      rate > 192000) {
    throw notWav;
  }

  final width = bits ~/ 8;
  final frames = sound.length ~/ (width * channels);
  if (frames > maxSeconds * rate) {
    throw SoundProblem(
      'This file is longer than $maxSeconds seconds. Choose a shorter one.',
    );
  }
  double frame(int index) {
    if (index >= frames) return 0;
    var sum = 0.0;
    for (var channel = 0; channel < channels; channel++) {
      sum += read((index * channels + channel) * width);
    }
    return sum / channels;
  }

  final result = Int16List(frames * toneRate ~/ rate);
  var loudest = 0;
  for (var i = 0; i < result.length; i++) {
    final place = i * rate / toneRate;
    final before = place.floor();
    final part = place - before;
    final value = frame(before) * (1 - part) + frame(before + 1) * part;
    result[i] = (value.clamp(-1, 1) * 32767).round();
    loudest = max(loudest, result[i].abs());
  }
  if (loudest < 32767 ~/ 100) {
    throw const SoundProblem(
      'This file is almost silent. Choose a louder one.',
    );
  }
  return result;
}
