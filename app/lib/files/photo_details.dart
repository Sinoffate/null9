import 'dart:math';
import 'dart:typed_data';

import '../api/models.dart';
import 'image_check.dart';

/// Returns a copy of a picture without its place, time, camera and other notes. The
/// picture itself is copied as it is, so it loses no quality.
///
/// Only parts known to be needed for drawing are kept, so a kind of note that this
/// code has never heard of goes too. So does anything after the end of the picture,
/// where phones put video clips and extra photos.
///
/// Two things stay: the colour profile, which can name the screen or camera, and any
/// unknown part inside a frame of an animated WebP.
///
/// Returns null when the file is damaged or is not a picture that
/// [readImageFacts] knows. It may then still hold such details.
Uint8List? removePhotoDetails(Uint8List bytes) {
  final facts = readImageFacts(bytes);
  if (facts == null) return null;
  try {
    return switch (facts.format) {
      ImageFormat.jpeg => _cleanJpeg(bytes),
      ImageFormat.png => _cleanPng(bytes),
      ImageFormat.gif => _cleanGif(bytes),
      ImageFormat.webp => _cleanWebp(bytes),
    };
  } on RangeError {
    // The file ends in the middle of a part.
    return null;
  }
}

/// How large a picture is once it is the right way up. Null when it is damaged, or is not a
/// picture that the app shows.
PictureShape? readPictureShape(Uint8List bytes) {
  final facts = readImageFacts(bytes);
  if (facts == null || !isSafeToDecode(facts)) return null;
  final (:format, :width, :height) = facts;
  return format == ImageFormat.jpeg && _isOnItsSide(bytes)
      ? (width: height, height: width)
      : (width: width, height: height);
}

bool _isOnItsSide(Uint8List jpeg) {
  final data = ByteData.sublistView(jpeg);
  var pos = 2;
  while (pos + 4 <= jpeg.length && jpeg[pos] == 0xFF) {
    final marker = jpeg[pos + 1];
    if (marker == 0xFF) {
      pos++;
      continue;
    }
    if (marker == 0xDA || marker == 0xD9 || isBareJpegMarker(marker)) break;
    final end = min(pos + 2 + data.getUint16(pos + 2), jpeg.length);
    if (end < pos + 4) break;
    final part = Uint8List.sublistView(jpeg, pos, end);
    if (marker == 0xE1 && startsWithBytes(part, 4, 'Exif\u0000\u0000')) {
      return _orientation(Uint8List.sublistView(part, 10)) >= 5;
    }
    pos = end;
  }
  return false;
}

Uint8List? _cleanJpeg(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final result = BytesBuilder(copy: false)..add([0xFF, 0xD8]);
  var orientation = 1;
  var wroteOrientation = false;
  var pos = 2;
  while (true) {
    if (bytes[pos] != 0xFF) return null;
    final marker = bytes[pos + 1];
    if (marker == 0xFF) {
      pos++;
      continue;
    }
    if (marker == 0xD9) {
      result.add([0xFF, 0xD9]);
      return result.takeBytes();
    }
    if (isBareJpegMarker(marker)) return null;
    final end = pos + 2 + data.getUint16(pos + 2);
    if (end < pos + 4) return null;
    final part = Uint8List.sublistView(bytes, pos, end);

    if (marker == 0xE1 && startsWithBytes(part, 4, 'Exif\u0000\u0000')) {
      if (orientation == 1) {
        orientation = _orientation(Uint8List.sublistView(part, 10));
      }
    } else if (marker == 0xE0 && startsWithBytes(part, 4, 'JFIF\u0000')) {
      result.add(_withoutPreview(part));
    } else if (_keepInJpeg(marker, part)) {
      // Phones store a sideways picture and a note to turn it.
      if (!wroteOrientation && orientation != 1) {
        result.add(_orientationPart(orientation));
        wroteOrientation = true;
      }
      result.add(part);
    }
    pos = end;

    if (marker == 0xDA) {
      final start = pos;
      // In picture data, 0xFF is followed by 0 or by a restart marker, D0 to D7.
      while (bytes[pos] != 0xFF ||
          bytes[pos + 1] == 0 ||
          (bytes[pos + 1] >= 0xD0 && bytes[pos + 1] <= 0xD7)) {
        pos++;
      }
      result.add(Uint8List.sublistView(bytes, start, pos));
    }
  }
}

bool _keepInJpeg(int marker, Uint8List part) => switch (marker) {
  0xE2 => startsWithBytes(part, 4, 'ICC_PROFILE\u0000'),
  0xEE => startsWithBytes(part, 4, 'Adobe'),
  // Tables, sizes and picture data.
  >= 0xC0 && <= 0xDF => true,
  _ => false,
};

/// The JFIF part, which says how dense the pixels are, without its small preview. The
/// preview can show what someone cropped out.
Uint8List _withoutPreview(Uint8List part) =>
    Uint8List.fromList([0xFF, 0xE0, 0, 16, ...part.sublist(4, 16), 0, 0]);

/// Reads which way up the picture is, from 1 to 8. 1 is upright.
int _orientation(Uint8List tiff) {
  try {
    final data = ByteData.sublistView(tiff);
    final endian = startsWithBytes(tiff, 0, 'II') ? Endian.little : Endian.big;
    final directory = data.getUint32(4, endian);
    final count = data.getUint16(directory, endian);
    for (var i = 0; i < count; i++) {
      final entry = directory + 2 + i * 12;
      if (data.getUint16(entry, endian) == 0x0112) {
        final value = data.getUint16(entry + 8, endian);
        return value >= 1 && value <= 8 ? value : 1;
      }
    }
  } on RangeError {
    // Damaged notes are dropped like any others.
  }
  return 1;
}

/// The smallest note that holds only which way up the picture is.
Uint8List _orientationPart(int orientation) => Uint8List.fromList([
  0xFF, 0xE1, 0, 34, //
  ...'Exif\u0000\u0000MM'.codeUnits, 0, 42, 0, 0, 0, 8, // The list starts at 8.
  0, 1, // One entry: orientation, a 16-bit number, one of them.
  0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0,
  0, 0, 0, 0,
]);

Uint8List? _cleanPng(Uint8List bytes) {
  const keep = {
    'IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS', 'gAMA', 'cHRM', 'sRGB', 'iCCP', //
    'cICP', 'sBIT', 'bKGD', 'pHYs', 'acTL', 'fcTL', 'fdAT',
  };
  final data = ByteData.sublistView(bytes);
  final result = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(bytes, 0, 8));
  var pos = 8;
  while (true) {
    final type = String.fromCharCodes(bytes, pos + 4, pos + 8);
    final end = pos + 12 + data.getUint32(pos);
    final part = Uint8List.sublistView(bytes, pos, end);
    if (keep.contains(type)) result.add(part);
    if (type == 'IEND') return result.takeBytes();
    pos = end;
  }
}

Uint8List? _cleanWebp(Uint8List bytes) {
  const keep = {'VP8 ', 'VP8L', 'VP8X', 'ALPH', 'ANIM', 'ANMF', 'ICCP'};
  final data = ByteData.sublistView(bytes);
  final parts = BytesBuilder(copy: false);
  final fileEnd = 8 + data.getUint32(4, Endian.little);
  if (fileEnd > bytes.length) return null;
  var pos = 12;
  while (pos + 8 <= fileEnd) {
    final type = String.fromCharCodes(bytes, pos, pos + 4);
    final size = data.getUint32(pos + 4, Endian.little);
    final end = pos + 8 + size + (size & 1);
    if (keep.contains(type)) {
      final part = Uint8List.fromList(Uint8List.sublistView(bytes, pos, end));
      // Two bits say that camera notes follow.
      if (type == 'VP8X') part[8] &= ~0x0C;
      parts.add(part);
    }
    pos = end;
  }
  final body = parts.takeBytes();
  final header = ByteData(12)..setUint32(4, body.length + 4, Endian.little);
  final head = header.buffer.asUint8List()
    ..setAll(0, 'RIFF'.codeUnits)
    ..setAll(8, 'WEBP'.codeUnits);
  return Uint8List.fromList([...head, ...body]);
}

Uint8List? _cleanGif(Uint8List bytes) {
  final result = BytesBuilder(copy: false);

  /// The end of a run of data blocks, each led by its length and closed by a 0.
  int afterBlocks(int from) {
    var pos = from;
    while (bytes[pos] != 0) {
      pos += 1 + bytes[pos];
    }
    return pos + 1;
  }

  var pos = 13 + gifColourBytes(bytes[10]);
  result.add(Uint8List.sublistView(bytes, 0, pos));
  while (true) {
    switch (bytes[pos]) {
      case 0x3B:
        result.add([0x3B]);
        return result.takeBytes();
      case 0x2C:
        // An outline, its colours, one byte of settings, then the picture data.
        final end = afterBlocks(pos + 10 + gifColourBytes(bytes[pos + 9]) + 1);
        result.add(Uint8List.sublistView(bytes, pos, end));
        pos = end;
      case 0x21:
        final end = afterBlocks(pos + 2);
        // Timing and transparency, or how often to repeat.
        if (bytes[pos + 1] == 0xF9 ||
            startsWithBytes(bytes, pos + 1, '\u00FF\u000BNETSCAPE2.0')) {
          result.add(Uint8List.sublistView(bytes, pos, end));
        }
        pos = end;
      default:
        return null;
    }
  }
}
