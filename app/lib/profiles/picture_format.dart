import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// How wide and high a still profile picture is, in pixels.
const stillSide = 256;

/// Smaller, because there are many of them in a file.
const movingSide = 128;
const maxFrames = 100;

/// Each frame stays for at least this long, in milliseconds.
const minFrameTime = 40;
const maxPictureBytes = 1000 * 1000;

/// An emoji is [movingSide] pixels wide and high, still or moving.
const maxEmojiBytes = 500 * 1000;

/// A sticker has any shape, and at most this many pixels on a side.
const stickerSide = 320;
const maxStickerBytes = 500 * 1000;

/// The most pixels on a side of the picture in a theme.
const backdropSide = 1600;

/// So that the whole theme fits in a file of 1 MB, where this takes a third more.
const maxBackdropBytes = 740 * 1000;

const _start = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// 8 bits for each of red, green and blue, not interlaced.
const _backdropKind = [8, 2, 0, 0, 0];

/// One picture as plain pixels: red, green, blue and opacity for each, a byte each.
typedef Frame = ({Uint8List pixels, int milliseconds});

/// Whether this is a picture as the app makes them, still or moving. The server is not
/// trusted to have checked, so nothing else may reach a decoder.
///
/// Also unpacks the pixels, to be sure that there are no more than there should be.
bool isProfilePicture(Uint8List bytes) =>
    _isSafe(bytes, maxPictureBytes, _isSquare(stillSide));

/// The same for an emoji.
bool isEmojiPicture(Uint8List bytes) =>
    _isSafe(bytes, maxEmojiBytes, _isSquare(movingSide));

/// The same for a sticker.
bool isStickerPicture(Uint8List bytes) => _isSafe(
  bytes,
  maxStickerBytes,
  (width, height, {required moves}) =>
      width > 0 && height > 0 && width <= stickerSide && height <= stickerSide,
);

/// Whether a picture may have this size.
typedef _Fits = bool Function(int width, int height, {required bool moves});

_Fits _isSquare(int stillSide) =>
    (width, height, {required moves}) =>
        width == height && width == (moves ? movingSide : stillSide);

bool _isSafe(Uint8List bytes, int maxBytes, _Fits fits) {
  if (bytes.length > maxBytes) return false;
  try {
    return _check(bytes, fits);
  } on RangeError {
    // It ends in the middle of a part.
    return false;
  } on FormatException {
    // The packed pixels are damaged.
    return false;
  }
}

/// The pixels of a picture as the app makes them for themes: red, green, blue and opacity
/// for each, a byte each. Null for anything else.
///
/// It unpacks them itself, so that nothing from a stranger's theme reaches a decoder that
/// is not written in Dart.
({int width, int height, Uint8List pixels})? readBackdrop(Uint8List bytes) {
  if (bytes.length > maxBackdropBytes) return null;
  try {
    return _readBackdrop(bytes);
  } on RangeError {
    return null;
  } on FormatException {
    return null;
  }
}

({int width, int height, Uint8List pixels})? _readBackdrop(Uint8List bytes) {
  for (var i = 0; i < _start.length; i++) {
    if (bytes[i] != _start[i]) return null;
  }
  final parts = _Parts(bytes);
  final header = parts.next();
  if (header.kind != 'IHDR' || header.data.length != 13) return null;
  final sizes = ByteData.sublistView(header.data);
  final width = sizes.getUint32(0), height = sizes.getUint32(4);
  if (width == 0 || height == 0) return null;
  if (width > backdropSide || height > backdropSide) return null;
  for (var i = 0; i < _backdropKind.length; i++) {
    if (header.data[8 + i] != _backdropKind[i]) return null;
  }
  final unpacked = _Collector((width * 3 + 1) * height);
  final packed = ZLibDecoder().startChunkedConversion(unpacked);
  var next = parts.next();
  if (next.kind != 'IDAT') return null;
  while (next.kind == 'IDAT') {
    packed.add(next.data);
    next = parts.next();
  }
  if (next.kind != 'IEND' || next.data.isNotEmpty || !parts.isAtEnd) {
    return null;
  }
  packed.close();
  if (!unpacked.isFull) return null;
  return (
    width: width,
    height: height,
    pixels: _undoDifferences(unpacked.bytes, width, height),
  );
}

/// Turns rows of differences between neighbours, three bytes for each pixel, back into
/// pixels.
Uint8List _undoDifferences(Uint8List rows, int width, int height) {
  final row = width * 3;
  final pixels = Uint8List(width * height * 4);
  var before = Uint8List(row);
  for (var y = 0; y < height; y++) {
    final start = y * (row + 1);
    final kind = rows[start];
    final now = Uint8List.sublistView(rows, start + 1, start + 1 + row);
    if (kind > 4) throw const FormatException('Unknown differences');
    for (var x = 0; x < row; x++) {
      final left = x < 3 ? 0 : now[x - 3];
      final up = before[x];
      now[x] += switch (kind) {
        0 => 0,
        1 => left,
        2 => up,
        3 => (left + up) >> 1,
        _ => _paeth(left, up, x < 3 ? 0 : before[x - 3]),
      };
    }
    for (var x = 0; x < width; x++) {
      final to = (y * width + x) * 4;
      pixels[to] = now[x * 3];
      pixels[to + 1] = now[x * 3 + 1];
      pixels[to + 2] = now[x * 3 + 2];
      pixels[to + 3] = 255;
    }
    before = now;
  }
  return pixels;
}

/// One part of a PNG file.
typedef _Part = ({String kind, Uint8List data});

class _Parts {
  _Parts(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int _at = _start.length;

  bool get isAtEnd => _at == _bytes.length;

  _Part next() {
    final size = _data.getUint32(_at);
    final from = _at + 8;
    final end = from + size;
    if (end + 4 > _bytes.length) throw RangeError.index(end, _bytes);
    final part = (
      kind: String.fromCharCodes(_bytes, _at + 4, from),
      data: Uint8List.sublistView(_bytes, from, end),
    );
    if (_data.getUint32(end) != _checksum(_bytes, _at + 4, end)) {
      throw const FormatException('Damaged');
    }
    _at = end + 4;
    return part;
  }
}

bool _check(Uint8List bytes, _Fits fits) {
  for (var i = 0; i < _start.length; i++) {
    if (bytes[i] != _start[i]) return false;
  }
  final parts = _Parts(bytes);
  final header = parts.next();
  if (header.kind != 'IHDR' || header.data.length != 13) return false;
  final sizes = ByteData.sublistView(header.data);
  final wide = sizes.getUint32(0), high = sizes.getUint32(4);
  // 8 bits for each colour and the opacity, not interlaced.
  const plain = [8, 6, 0, 0, 0];
  for (var i = 0; i < plain.length; i++) {
    if (header.data[8 + i] != plain[i]) return false;
  }

  var next = parts.next();
  bool ends() => next.kind == 'IEND' && next.data.isEmpty && parts.isAtEnd;

  /// Reads the pixels of one picture, which has this many parts or more.
  bool pixels(String kind, int width, int height, int Function(_Part) from) {
    final unpacked = _Counter((width * 4 + 1) * height);
    final packed = ZLibDecoder().startChunkedConversion(unpacked);
    var hasAny = false;
    while (next.kind == kind) {
      packed.add(Uint8List.sublistView(next.data, from(next)));
      hasAny = true;
      next = parts.next();
    }
    if (!hasAny) return false;
    packed.close();
    return unpacked.isFull;
  }

  final moves = next.kind == 'acTL';
  if (!fits(wide, high, moves: moves)) return false;
  if (!moves) return pixels('IDAT', wide, high, (_) => 0) && ends();

  final frames = ByteData.sublistView(next.data).getUint32(0);
  if (next.data.length != 8 || frames < 2 || frames > maxFrames) return false;
  // Every part of a frame has the next number, apart from the pixels of the first.
  var count = 0;
  void checkNumber(_Part part) {
    if (ByteData.sublistView(part.data).getUint32(0) != count++) {
      throw const FormatException('Out of order');
    }
  }

  next = parts.next();
  for (var i = 0; i < frames; i++) {
    if (next.kind != 'fcTL' || next.data.length != 26) return false;
    checkNumber(next);
    final data = ByteData.sublistView(next.data);
    final width = data.getUint32(4), height = data.getUint32(8);
    final left = data.getUint32(12), top = data.getUint32(16);
    final perSecond = data.getUint16(22) == 0 ? 100 : data.getUint16(22);
    if (width == 0 ||
        height == 0 ||
        left + width > wide ||
        top + height > high ||
        i == 0 && (width != wide || height != high) ||
        data.getUint16(20) * 1000 < minFrameTime * perSecond ||
        next.data[24] > 2 ||
        next.data[25] > 1) {
      return false;
    }
    next = parts.next();
    final isRead = i == 0
        ? pixels('IDAT', width, height, (_) => 0)
        : pixels('fdAT', width, height, (part) {
            checkNumber(part);
            return 4;
          });
    if (!isRead) return false;
  }
  return ends();
}

/// Counts what is unpacked, and stops as soon as it is too much.
class _Counter implements Sink<List<int>> {
  _Counter(this._left);

  int _left;
  bool get isFull => _left == 0;

  @override
  void add(List<int> data) {
    _left -= data.length;
    if (_left < 0) throw const FormatException('Too much');
  }

  @override
  void close() {}
}

/// Keeps what is unpacked, and stops as soon as it is too much.
class _Collector implements Sink<List<int>> {
  _Collector(int size) : bytes = Uint8List(size);

  final Uint8List bytes;
  int _at = 0;
  bool get isFull => _at == bytes.length;

  @override
  void add(List<int> data) {
    if (data.length > bytes.length - _at) {
      throw const FormatException('Too much');
    }
    bytes.setAll(_at, data);
    _at += data.length;
  }

  @override
  void close() {}
}

/// Packs a picture for a theme, from pixels with opacity that nothing shows through.
/// Leaves out the last [bits] of every color, which makes it smaller.
Uint8List writeBackdrop(
  Uint8List pixels,
  int width,
  int height, {
  required int bits,
}) {
  final colours = Uint8List(width * height * 3);
  for (var i = 0; i < width * height; i++) {
    for (var part = 0; part < 3; part++) {
      colours[i * 3 + part] = pixels[i * 4 + part] >> bits << bits;
    }
  }
  final parts = BytesBuilder(copy: false)..add(_start);
  _write(parts, 'IHDR', [
    _numbers([width, height]),
    _backdropKind,
  ]);
  _write(parts, 'IDAT', [
    ZLibEncoder(level: 6).convert(_differences(colours, width, height, 3)),
  ]);
  _write(parts, 'IEND', const []);
  return parts.takeBytes();
}

/// Packs a still picture of [side] pixels.
Uint8List writeStill(Uint8List pixels, {int side = stillSide}) =>
    _still(pixels, side, side);

Uint8List _still(Uint8List pixels, int width, int height) {
  final parts = BytesBuilder(copy: false)..add(_header(width, height));
  _write(parts, 'IDAT', [_pack(_clean(pixels, 0), width, height)]);
  _write(parts, 'IEND', const []);
  return parts.takeBytes();
}

/// Packs a sticker from [frames] of this size. What moves gets fewer frames and colours if it
/// is too large otherwise, and can still be too large afterwards.
Uint8List writeSticker(List<Frame> frames, int width, int height) {
  if (frames.length > 1) {
    Uint8List? smallest;
    for (final (most, bits) in _smaller) {
      final parts = _moving(frames, most, bits, width, height);
      // Nothing in it moves.
      if (parts == null) break;
      if (parts.length <= maxStickerBytes) return parts;
      smallest = parts;
    }
    if (smallest != null) return smallest;
  }
  return _still(frames.first.pixels, width, height);
}

/// What a sticker takes at the server, so that everyone can look for the one of that size. So a
/// private message has it filled up to the next of a few sizes, with a part that every decoder
/// passes over.
Uint8List padSticker(Uint8List sticker) {
  // The size, the kind and the checksum of the part.
  const around = 12, end = 12;
  var size = _smallestPadded;
  while (size < sticker.length + around) {
    size *= 2;
  }
  final parts = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(sticker, 0, sticker.length - end));
  _write(parts, 'paDd', [Uint8List(size - sticker.length - around)]);
  parts.add(Uint8List.sublistView(sticker, sticker.length - end));
  return parts.takeBytes();
}

const _smallestPadded = 64 * 1024;

/// Packs [frames] of [movingSide] pixels so that they fit in [maxBytes], with fewer frames and colours
/// if there is no other way. Null if nothing in them moves.
Uint8List? writeMoving(List<Frame> frames, {int maxBytes = maxPictureBytes}) {
  Uint8List? moving(int most, int bits) =>
      _moving(frames, most, bits, movingSide, movingSide);
  for (final (most, bits) in _smaller) {
    final parts = moving(most, bits);
    if (parts == null || parts.length <= maxBytes) return parts;
  }
  // The first fits in a profile picture even if it cannot be packed at all, and the last
  // in an emoji.
  final parts = moving(15, 4);
  return parts == null || parts.length <= maxBytes ? parts : moving(7, 4);
}

/// Each way to write what moves, smaller than the one before: the most frames, and how many
/// bits to leave out of every colour.
const _smaller = [(maxFrames, 0), (maxFrames, 2), (66, 2), (40, 3), (25, 3)];

Uint8List _header(int width, int height) {
  final parts = BytesBuilder()..add(_start);
  _write(parts, 'IHDR', [
    _numbers([width, height]),
    const [8, 6, 0, 0, 0],
  ]);
  return parts.takeBytes();
}

/// What a frame changes, and for how long it stays.
class _Change {
  _Change(this.area, this.packed, this.isOver, this.milliseconds);

  final Rectangle<int> area;
  final Uint8List packed;

  /// Whether it is drawn over the frame before. Otherwise it replaces it.
  final bool isOver;
  int milliseconds;
}

Uint8List? _moving(
  List<Frame> frames,
  int most,
  int bits,
  int width,
  int height,
) {
  final changes = <_Change>[];
  Uint8List? before;
  for (final frame in _thin(frames, most)) {
    final pixels = _clean(frame.pixels, bits);
    if (before == null) {
      changes.add(
        _Change(
          Rectangle(0, 0, width, height),
          _pack(pixels, width, height),
          false,
          frame.milliseconds,
        ),
      );
    } else if (_changeBetween(before, pixels, width, height)
        case final change?) {
      changes.add(change..milliseconds = frame.milliseconds);
    } else {
      changes.last.milliseconds += frame.milliseconds;
    }
    before = pixels;
  }
  if (changes.length < 2) return null;

  final parts = BytesBuilder(copy: false)..add(_header(width, height));
  // Zero plays, which stands for no end.
  _write(parts, 'acTL', [
    _numbers([changes.length, 0]),
  ]);
  var count = 0;
  for (final (index, change) in changes.indexed) {
    final area = change.area;
    final time = ByteData(4)
      ..setUint16(0, min(change.milliseconds, 0xFFFF))
      ..setUint16(2, 1000);
    _write(parts, 'fcTL', [
      _numbers([count++, area.width, area.height, area.left, area.top]),
      time.buffer.asUint8List(),
      [0, change.isOver ? 1 : 0],
    ]);
    if (index == 0) {
      _write(parts, 'IDAT', [change.packed]);
    } else {
      _write(parts, 'fdAT', [
        _numbers([count++]),
        change.packed,
      ]);
    }
  }
  _write(parts, 'IEND', const []);
  return parts.takeBytes();
}

/// Leaves out frames, so that at most [most] stay and none is too short. The whole takes
/// as long as before.
List<Frame> _thin(List<Frame> frames, int most) {
  final total = frames.fold(0, (sum, frame) => sum + frame.milliseconds);
  final step = max(minFrameTime.toDouble(), total / most);
  final kept = <(int, Uint8List)>[];
  var at = 0;
  for (final frame in frames) {
    if (kept.length < most && (kept.isEmpty || at - kept.last.$1 >= step)) {
      kept.add((at, frame.pixels));
    }
    at += frame.milliseconds;
  }
  return [
    for (final (i, (start, pixels)) in kept.indexed)
      (
        pixels: pixels,
        milliseconds: max(
          minFrameTime,
          (i + 1 < kept.length ? kept[i + 1].$1 : total) - start,
        ),
      ),
  ];
}

/// Makes the pixels easier to pack: nothing hidden where they cannot be seen, and fewer
/// different colours when [bits] is above 0.
Uint8List _clean(Uint8List pixels, int bits) {
  final top = (1 << (8 - bits)) - 1;
  final levels = [
    for (var value = 0; value < 256; value++)
      ((value >> bits) * 255 / top).round(),
  ];
  final result = Uint8List(pixels.length);
  for (var i = 0; i < pixels.length; i += 4) {
    if (levels[pixels[i + 3]] == 0) continue;
    for (var j = i; j < i + 4; j++) {
      result[j] = levels[pixels[j]];
    }
  }
  return result;
}

/// Null if they are the same.
_Change? _changeBetween(
  Uint8List before,
  Uint8List now,
  int width,
  int height,
) {
  final old = Uint32List.sublistView(before);
  final fresh = Uint32List.sublistView(now);
  var (left, top, right, bottom) = (width, height, -1, -1);
  var isOver = true;
  for (var i = 0; i < fresh.length; i++) {
    if (fresh[i] == old[i]) continue;
    final x = i % width, y = i ~/ width;
    left = min(left, x);
    right = max(right, x);
    top = min(top, y);
    bottom = max(bottom, y);
    // Drawn over the old one, this would mix with it.
    if (now[i * 4 + 3] != 255) isOver = false;
  }
  if (right < 0) return null;
  final area = Rectangle(left, top, right - left + 1, bottom - top + 1);
  final pixels = Uint32List(area.width * area.height);
  for (var y = 0; y < area.height; y++) {
    for (var x = 0; x < area.width; x++) {
      final i = (top + y) * width + left + x;
      // See-through where nothing changed, which packs best.
      if (!isOver || fresh[i] != old[i]) {
        pixels[y * area.width + x] = fresh[i];
      }
    }
  }
  final packed = _pack(Uint8List.sublistView(pixels), area.width, area.height);
  return _Change(area, packed, isOver, 0);
}

/// Packs pixels in the smaller of two ways: as they are, which suits drawings, or as the
/// differences between neighbours, which suits photos.
Uint8List _pack(Uint8List pixels, int width, int height) {
  final row = width * 4;
  final plain = Uint8List((row + 1) * height);
  for (var y = 0; y < height; y++) {
    final to = y * (row + 1) + 1;
    plain.setRange(to, to + row, pixels, y * row);
  }
  final differences = _differences(pixels, width, height, 4);
  final packer = ZLibEncoder(level: 9);
  final (one, two) = (packer.convert(plain), packer.convert(differences));
  return Uint8List.fromList(one.length < two.length ? one : two);
}

/// The differences between neighbouring pixels of [size] bytes, row by row, each in the
/// way that leaves the smallest numbers.
Uint8List _differences(Uint8List pixels, int width, int height, int size) {
  final row = width * size;
  final differences = Uint8List((row + 1) * height);
  final tries = [for (var i = 0; i < 5; i++) Uint8List(row)];
  for (var y = 0; y < height; y++) {
    final from = y * row, to = y * (row + 1);
    final sums = List.filled(5, 0);
    for (var x = 0; x < row; x++) {
      final value = pixels[from + x];
      final left = x < size ? 0 : pixels[from + x - size];
      final up = y == 0 ? 0 : pixels[from + x - row];
      final corner = x < size || y == 0 ? 0 : pixels[from + x - row - size];
      final guesses = (0, left, up, (left + up) >> 1, _paeth(left, up, corner));
      void attempt(int kind, int guess) {
        final byte = (value - guess) & 0xFF;
        tries[kind][x] = byte;
        sums[kind] += byte < 128 ? byte : 256 - byte;
      }

      attempt(0, guesses.$1);
      attempt(1, guesses.$2);
      attempt(2, guesses.$3);
      attempt(3, guesses.$4);
      attempt(4, guesses.$5);
    }
    final best = sums.indexOf(sums.reduce(min));
    differences[to] = best;
    differences.setRange(to + 1, to + 1 + row, tries[best]);
  }
  return differences;
}

/// PNG's own guess at a value from those to the left, above, and in the corner between.
int _paeth(int left, int up, int corner) {
  final guess = left + up - corner;
  final toLeft = (guess - left).abs();
  final toUp = (guess - up).abs();
  final toCorner = (guess - corner).abs();
  if (toLeft <= toUp && toLeft <= toCorner) return left;
  return toUp <= toCorner ? up : corner;
}

Uint8List _numbers(List<int> all) {
  final data = ByteData(all.length * 4);
  for (final (i, number) in all.indexed) {
    data.setUint32(i * 4, number);
  }
  return data.buffer.asUint8List();
}

void _write(BytesBuilder to, String kind, List<List<int>> data) {
  final body = BytesBuilder()..add(ascii.encode(kind));
  data.forEach(body.add);
  final bytes = body.takeBytes();
  to
    ..add(_numbers([bytes.length - 4]))
    ..add(bytes)
    ..add(_numbers([_checksum(bytes, 0, bytes.length)]));
}

final _checksums = Uint32List.fromList([
  for (var n = 0; n < 256; n++)
    Iterable<int>.generate(8)
        .fold(n, (c, _) => c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1),
]);

/// The CRC-32 that ends every part of a PNG.
int _checksum(Uint8List bytes, int from, int end) {
  var sum = 0xFFFFFFFF;
  for (var i = from; i < end; i++) {
    sum = _checksums[(sum ^ bytes[i]) & 0xFF] ^ (sum >> 8);
  }
  return sum ^ 0xFFFFFFFF;
}
