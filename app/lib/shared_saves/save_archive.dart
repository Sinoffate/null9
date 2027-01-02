import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'save_exception.dart';
import 'save_names.dart';

/// How much Null9 unpacks. A small file could fill the drive otherwise.
class SaveLimits {
  const SaveLimits({
    this.files = 20000,
    this.oneFile = 1 << 30,
    this.all = 2 << 30,
    this.packedFrom = 64 << 20,
    this.packedTimes = 100,
    this.names = 4 << 20,
  });

  /// Together with the folders.
  final int files;

  /// In bytes, once unpacked.
  final int oneFile;
  final int all;

  /// A save that is larger than [packedFrom] once unpacked may be at most [packedTimes] as
  /// large as it was. Smaller ones do no harm, and an empty map packs very well.
  final int packedFrom;
  final int packedTimes;

  /// Of the list with all names, in bytes. The server takes no longer one.
  final int names;
}

/// A file or folder in a save. Its name was checked.
class SaveEntry {
  const SaveEntry._(
    this.parts,
    this.isFolder,
    this.size,
    this._crc,
    this._start,
    this._packedSize,
    this._isPacked,
  );

  final List<String> parts;
  final bool isFolder;
  final int size;
  final int _crc;
  final int _start;
  final int _packedSize;
  final bool _isPacked;
}

/// Reads a save, which is a zip file that someone else made.
///
/// It takes only the plain kind of zip that Null9 makes: files one after the other without
/// gaps, each described the same way in both places, and nothing before, between or after
/// them. So no two programs can read different things from it, and no two files can share
/// their bytes. It refuses extra fields, comments, passwords, sizes that come after the file, and
/// other ways to pack than "deflate".
///
/// Packed data can end before the size that it gives. What is behind it is never written.
class SaveArchive {
  SaveArchive._(this._file, this.entries);

  /// Looks at every name and size, and unpacks nothing. Throws a [SaveRefused].
  ///
  /// [file] has to stay open for as long as [contentOf] is used.
  factory SaveArchive.read(RandomAccessFile file, SaveLimits limits) =>
      SaveArchive._(file, List.unmodifiable(_Reader(file, limits).read()));

  static const _pieceSize = 1 << 16;

  final RandomAccessFile _file;
  final List<SaveEntry> entries;

  /// The file, piece by piece, and never more than it says it has. Throws a [SaveRefused]
  /// if it is not what it says. That can come after the last piece.
  Iterable<List<int>> contentOf(SaveEntry entry) sync* {
    Never refuse() =>
        throw SaveRefused(SaveProblem.damaged, entry.parts.join('/'));

    var left = entry.size;
    var crc = 0xFFFFFFFF;
    for (final piece in entry._isPacked ? _unpack(entry) : _pieces(entry)) {
      left -= piece.length;
      if (left < 0) refuse();
      crc = addToCrc(crc, piece);
      yield piece;
    }
    if (left != 0 || crc ^ 0xFFFFFFFF != entry._crc) refuse();
  }

  Iterable<Uint8List> _pieces(SaveEntry entry) sync* {
    var place = entry._start;
    final end = place + entry._packedSize;
    while (place < end) {
      final piece = _read(_file, place, min(_pieceSize, end - place));
      place += piece.length;
      yield piece;
    }
  }

  Iterable<List<int>> _unpack(SaveEntry entry) sync* {
    final filter = RawZLibFilter.inflateFilter(raw: true);

    // A few bytes can hold a very large file, so it comes in pieces too.
    List<int>? next({bool end = false}) {
      try {
        return filter.processed(flush: end, end: end);
      } on FormatException {
        throw SaveRefused(SaveProblem.damaged, entry.parts.join('/'));
      }
    }

    for (final packed in _pieces(entry)) {
      filter.process(packed, 0, packed.length);
      for (var piece = next(); piece != null; piece = next()) {
        yield piece;
      }
    }
    for (var piece = next(end: true); piece != null; piece = next(end: true)) {
      yield piece;
    }
  }
}

Uint8List _read(RandomAccessFile file, int place, int length) {
  file.setPositionSync(place);
  final bytes = file.readSync(length);
  // Someone made it shorter meanwhile.
  if (bytes.length != length) throw const SaveRefused(SaveProblem.damaged);
  return bytes;
}

final _crcTable = Uint32List.fromList([
  for (var byte = 0; byte < 256; byte++)
    Iterable<int>.generate(8)
        .fold(byte, (crc, _) => crc.isOdd ? (crc >> 1) ^ 0xEDB88320 : crc >> 1),
]);

/// Goes on with a CRC-32 that began as 0xFFFFFFFF. The result is its opposite.
int addToCrc(int crc, List<int> bytes) {
  final table = _crcTable;
  var sum = crc;
  for (var i = 0; i < bytes.length; i++) {
    sum = table[(sum ^ bytes[i]) & 0xFF] ^ (sum >> 8);
  }
  return sum;
}

/// Numbers in a zip file have their lowest byte first.
extension on ByteData {
  int two(int place) => getUint16(place, Endian.little);
  int four(int place) => getUint32(place, Endian.little);
}

class _Reader {
  _Reader(this._file, this._limits) : _length = _file.lengthSync();

  static const _fileMark = 0x04034B50;
  static const _fileHead = 30;
  static const _listMark = 0x02014B50;
  static const _listHead = 46;
  static const _endMark = 0x06054B50;
  static const _endHead = 22;
  static const _longestName = 1024;

  /// How hard the packing tried, and that names are UTF-8. Nothing else.
  static const _knownFlags = 0x0806;
  static const _namesAreText = 0x0800;

  final RandomAccessFile _file;
  final SaveLimits _limits;
  final int _length;

  /// How each place is written, and whether it is a folder, by its name in one case. Windows
  /// would write "a.txt" and "A.TXT" into the same file.
  final _taken = <String, (String, bool)>{};

  Never _refuse([SaveProblem problem = SaveProblem.damaged, String? name]) =>
      throw SaveRefused(problem, name);

  List<SaveEntry> read() {
    if (_length < _endHead) _refuse();
    final end = _view(_length - _endHead, _endHead);
    final count = end.two(10);
    final listLength = end.four(12);
    final listStart = end.four(16);
    if (end.four(0) != _endMark ||
        // It is in one part.
        end.four(4) != 0 ||
        end.two(8) != count ||
        // No comment, and nothing between the list and its end.
        end.two(20) != 0 ||
        listStart + listLength != _length - _endHead) {
      _refuse();
    }
    if (count == 0) _refuse();
    if (count > _limits.files || listLength > _limits.names) {
      _refuse(SaveProblem.tooLarge);
    }
    if (listLength > count * (_listHead + _longestName)) _refuse();

    final list = _view(listStart, listLength);
    final entries = <SaveEntry>[];
    var place = 0;
    var next = 0;
    var size = 0;
    for (var i = 0; i < count; i++) {
      if (place + _listHead > listLength) _refuse();
      final nameLength = list.two(place + 28);
      final after = place + _listHead + nameLength;
      if (list.four(place) != _listMark || after > listLength) _refuse();
      final entry = _entry(
        ByteData.sublistView(list, place, place + _listHead),
        Uint8List.sublistView(list, place + _listHead, after),
        next,
        listStart,
      );
      entries.add(entry);
      place = after;
      next = entry._start + entry._packedSize;
      size += entry.size;
      if (size > _limits.all) _refuse(SaveProblem.tooLarge);
    }
    if (place != listLength || next != listStart) _refuse();
    if (size > _limits.packedFrom && size > _length * _limits.packedTimes) {
      _refuse(SaveProblem.tooLarge);
    }
    return entries;
  }

  ByteData _view(int place, int length) =>
      ByteData.sublistView(_read(_file, place, length));

  /// Checks one line of the list, and that the file itself starts at [start] and says the
  /// same.
  SaveEntry _entry(ByteData line, Uint8List nameBytes, int start, int end) {
    final flags = line.two(8);
    final method = line.two(10);
    final packedSize = line.four(20);
    final size = line.four(24);
    final contentStart = start + _fileHead + nameBytes.length;
    if (flags & ~_knownFlags != 0 ||
        (method != 0 && method != 8) ||
        (method == 0 && size != packedSize) ||
        // Extra fields, a comment, and other parts of the zip.
        line.two(30) != 0 ||
        line.two(32) != 0 ||
        line.two(34) != 0 ||
        line.four(42) != start ||
        contentStart + packedSize > end) {
      _refuse();
    }
    _checkStart(line, nameBytes, start);

    final name = _nameOf(nameBytes, flags);
    final isFolder = name.endsWith('/');
    _checkKind(line.four(38), isFolder, name);
    if (isFolder && (size != 0 || packedSize != 0)) _refuse();
    if (size > _limits.oneFile) _refuse(SaveProblem.tooLarge, name);
    final parts = partsOfSavePath(
      isFolder ? name.substring(0, name.length - 1) : name,
    );
    _take(parts, isFolder, name);
    return SaveEntry._(
      List.unmodifiable(parts),
      isFolder,
      size,
      line.four(16),
      contentStart,
      packedSize,
      method == 8,
    );
  }

  void _checkStart(ByteData line, Uint8List nameBytes, int start) {
    final bytes = _read(_file, start, _fileHead + nameBytes.length);
    final head = ByteData.sublistView(bytes);
    if (head.four(0) != _fileMark || head.two(28) != 0) _refuse();
    // The needed version, flags, method, time, checksum, both sizes and the name's length.
    for (var i = 4; i < 28; i++) {
      if (head.getUint8(i) != line.getUint8(i + 2)) _refuse();
    }
    for (var i = 0; i < nameBytes.length; i++) {
      if (bytes[_fileHead + i] != nameBytes[i]) _refuse();
    }
  }

  String _nameOf(Uint8List bytes, int flags) {
    if (flags & _namesAreText == 0 && bytes.any((byte) => byte > 0x7F)) {
      _refuse(SaveProblem.badName);
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      _refuse(SaveProblem.badName);
    }
  }

  /// Links and special files say so here, for Linux in the upper half and for Windows in the
  /// lower.
  void _checkKind(int attributes, bool isFolder, String name) {
    const device = 0x40;
    const link = 0x400;
    const folder = 0x10;
    final kind = attributes >> 28;
    final isFine =
        (kind == 0 || kind == (isFolder ? 0x4 : 0x8)) &&
        attributes & (device | link) == 0 &&
        (isFolder || attributes & folder == 0);
    if (!isFine) _refuse(SaveProblem.leadsElsewhere, name);
  }

  /// Remembers a place and the folders above it, which may only be in names.
  void _take(List<String> parts, bool isFolder, String name) {
    for (var depth = 1; depth <= parts.length; depth++) {
      final path = parts.take(depth).join('/');
      final isLast = depth == parts.length;
      final isFolderHere = !isLast || isFolder;
      final key = path.toUpperCase().toLowerCase();
      final before = _taken[key];
      if (before == null) {
        _taken[key] = (path, isFolderHere);
        if (_taken.length > _limits.files) _refuse(SaveProblem.tooLarge);
      } else if (!isFolderHere || before != (path, true)) {
        _refuse(SaveProblem.badName, name);
      }
    }
  }
}
