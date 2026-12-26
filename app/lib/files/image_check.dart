import 'dart:math';
import 'dart:typed_data';

enum ImageFormat { jpeg, png, gif, webp }

/// What an image file says about itself, read without decoding it.
typedef ImageFacts = ({ImageFormat format, int width, int height});

/// The most bytes the app reads into memory for a picture.
const maxImageBytes = 25 * 1024 * 1024;

/// Decoding takes four bytes for each pixel, so this is at most 200 MB. It fits the
/// photos that phones take.
const maxImagePixels = 50 * 1000 * 1000;

/// Graphics cards refuse larger sides.
const maxImageSide = 16384;

/// Reads the format and size from the start of a file. The name of a file proves
/// nothing, so it is not used. Returns null for anything that is not a picture the
/// app shows.
ImageFacts? readImageFacts(Uint8List bytes) {
  final facts = _png(bytes) ?? _gif(bytes) ?? _webp(bytes) ?? _jpeg(bytes);
  return facts == null || facts.width == 0 || facts.height == 0 ? null : facts;
}

/// Whether a picture is small enough to open. A small file can hold an enormous
/// picture.
bool isSafeToDecode(ImageFacts facts) =>
    facts.width <= maxImageSide &&
    facts.height <= maxImageSide &&
    facts.width * facts.height <= maxImagePixels;

bool startsWithBytes(Uint8List bytes, int offset, String ascii) {
  if (offset + ascii.length > bytes.length) return false;
  for (var i = 0; i < ascii.length; i++) {
    if (bytes[offset + i] != ascii.codeUnitAt(i)) return false;
  }
  return true;
}

ImageFacts? _png(Uint8List bytes) {
  if (bytes.length < 24 ||
      !startsWithBytes(bytes, 0, '\u0089PNG\r\n\u001A\n') ||
      !startsWithBytes(bytes, 12, 'IHDR')) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  return (
    format: ImageFormat.png,
    width: data.getUint32(16),
    height: data.getUint32(20),
  );
}

ImageFacts? _gif(Uint8List bytes) {
  if (bytes.length < 10 ||
      !(startsWithBytes(bytes, 0, 'GIF87a') ||
          startsWithBytes(bytes, 0, 'GIF89a'))) {
    return null;
  }
  final frame = _firstGifFrame(bytes);
  if (frame == null) return null;
  final data = ByteData.sublistView(bytes);
  int number(int offset) => data.getUint16(offset, Endian.little);
  // The decoder makes the picture larger when its first frame does not fit.
  return (
    format: ImageFormat.gif,
    width: max(number(6), number(frame + 1) + number(frame + 5)),
    height: max(number(8), number(frame + 3) + number(frame + 7)),
  );
}

/// Where the outline of the first frame starts.
int? _firstGifFrame(Uint8List bytes) {
  var pos = 13 + gifColourBytes(bytes[10]);
  while (pos + 10 <= bytes.length) {
    if (bytes[pos] == 0x2C) return pos;
    if (bytes[pos] != 0x21) return null;
    pos += 2;
    while (pos < bytes.length && bytes[pos] != 0) {
      pos += 1 + bytes[pos];
    }
    pos++;
  }
  return null;
}

/// The size of the colour table that these settings announce.
int gifColourBytes(int settings) =>
    settings & 0x80 == 0 ? 0 : 3 << ((settings & 7) + 1);

/// Whether a JPEG marker stands alone, with no length after it. None belongs between
/// the parts of a picture, and decoders disagree on what follows one.
bool isBareJpegMarker(int marker) =>
    marker <= 0x01 || (marker >= 0xD0 && marker <= 0xD7);

ImageFacts? _webp(Uint8List bytes) {
  if (bytes.length < 30 ||
      !startsWithBytes(bytes, 0, 'RIFF') ||
      !startsWithBytes(bytes, 8, 'WEBP')) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  final (int, int)? size;
  if (startsWithBytes(bytes, 12, 'VP8X')) {
    size = (
      1 + (data.getUint32(24, Endian.little) & 0xFFFFFF),
      1 + (data.getUint32(26, Endian.little) >> 8),
    );
  } else if (startsWithBytes(bytes, 12, 'VP8L') && bytes[20] == 0x2F) {
    final packed = data.getUint32(21, Endian.little);
    size = (1 + (packed & 0x3FFF), 1 + ((packed >> 14) & 0x3FFF));
  } else if (startsWithBytes(bytes, 12, 'VP8 ') &&
      startsWithBytes(bytes, 23, '\u009D\u0001\u002A')) {
    size = (
      data.getUint16(26, Endian.little) & 0x3FFF,
      data.getUint16(28, Endian.little) & 0x3FFF,
    );
  } else {
    size = null;
  }
  return size == null
      ? null
      : (format: ImageFormat.webp, width: size.$1, height: size.$2);
}

ImageFacts? _jpeg(Uint8List bytes) {
  if (!startsWithBytes(bytes, 0, '\u00FF\u00D8\u00FF')) return null;
  final data = ByteData.sublistView(bytes);
  var pos = 2;
  while (pos + 4 <= bytes.length && bytes[pos] == 0xFF) {
    final marker = bytes[pos + 1];
    // Any number of 0xFF bytes may come before a marker.
    if (marker == 0xFF) {
      pos++;
      continue;
    }
    // C4, C8 and CC are the only markers in this range that hold no size.
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        !const [0xC4, 0xC8, 0xCC].contains(marker)) {
      if (pos + 9 > bytes.length) return null;
      return (
        format: ImageFormat.jpeg,
        width: data.getUint16(pos + 7),
        height: data.getUint16(pos + 5),
      );
    }
    // The picture itself starts at DA, so a size should have come first.
    if (marker == 0xDA || marker == 0xD9 || isBareJpegMarker(marker)) {
      return null;
    }
    final length = data.getUint16(pos + 2);
    if (length < 2) return null;
    pos += 2 + length;
  }
  return null;
}
