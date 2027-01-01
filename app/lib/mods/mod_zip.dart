import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'mod_list.dart';

/// Reads single small texts from a zip file with a mod, which a stranger made. It unpacks
/// them in memory, never writes, and never looks into a zip inside the zip.
///
/// It takes more kinds of zip than `SaveArchive` does, because mods are made with many
/// programs: Java writes the sizes after each file, and others add extra fields. So
/// only the list at the end counts, and a name that stands there twice can't be read.
class ModZip {
  ModZip._(this._file, this._listStart, this._files);

  /// Looks only at the list. Throws a [ModFileException].
  factory ModZip.read(ModFile file) {
    final tailStart = max(0, file.length - _endHead - 0xFFFF);
    final tail = file.read(tailStart, file.length - tailStart);
    final end = _endIn(tail);
    final count = end.two(10);
    final listLength = end.four(12);
    final listStart = end.four(16);
    // In one part, and nothing between the list and its end. That also leaves out zips
    // over 4 GB, which write their sizes elsewhere.
    if (end.four(4) != 0 ||
        end.two(8) != count ||
        listStart + listLength != tailStart + end.offsetInBytes ||
        listLength > file.limits.oneList) {
      throw const ModFileException();
    }

    final list = ByteData.sublistView(file.read(listStart, listLength));
    final files = <String, ByteData?>{};
    var place = 0;
    for (var i = 0; i < count; i++) {
      if (place + _listHead > listLength || list.four(place) != _listMark) {
        throw const ModFileException();
      }
      final nameEnd = place + _listHead + list.two(place + 28);
      final next = nameEnd + list.two(place + 30) + list.two(place + 32);
      if (next > listLength) throw const ModFileException();
      final nameBytes = Uint8List.sublistView(list, place + _listHead, nameEnd);
      final name = utf8.decode(nameBytes, allowMalformed: true);
      files[name] = files.containsKey(name)
          ? null
          : ByteData.sublistView(list, place, nameEnd);
      place = next;
    }
    if (place != listLength) throw const ModFileException();
    return ModZip._(file, listStart, files);
  }

  static const _fileMark = 0x04034B50;
  static const _fileHead = 30;
  static const _listMark = 0x02014B50;
  static const _listHead = 46;
  static const _endMark = 0x06054B50;
  static const _endHead = 22;
  static const _hasPassword = 0x0001;

  final ModFile _file;
  final int _listStart;

  /// The line of the list with its name, for each name. Null if it is there more than once.
  final Map<String, ByteData?> _files;

  /// The end of the list, which a comment can follow.
  static ByteData _endIn(Uint8List tail) {
    final view = ByteData.sublistView(tail);
    for (var place = tail.length - _endHead; place >= 0; place--) {
      if (view.four(place) == _endMark &&
          place + _endHead + view.two(place + 20) == tail.length) {
        return ByteData.sublistView(tail, place, place + _endHead);
      }
    }
    throw const ModFileException();
  }

  /// The text in the file called [name]. Null if there is none. Throws a [ModFileException]
  /// if it is damaged or too long.
  String? text(String name) {
    if (!_files.containsKey(name)) return null;
    final about = _files[name];
    if (about == null) throw const ModFileException();
    final method = about.two(10);
    final packedSize = about.four(20);
    final size = about.four(24);
    final start = about.four(42);
    final longest = _file.limits.oneText;
    if (about.two(8) & _hasPassword != 0 ||
        (method != 0 && method != 8) ||
        (method == 0 && size != packedSize) ||
        size > longest ||
        packedSize > longest) {
      throw const ModFileException();
    }

    final nameLength = about.two(28);
    final bytes = _file.read(start, _fileHead + nameLength);
    final head = ByteData.sublistView(bytes);
    if (head.four(0) != _fileMark || head.two(26) != nameLength) {
      throw const ModFileException();
    }
    for (var i = 0; i < nameLength; i++) {
      if (bytes[_fileHead + i] != about.getUint8(_listHead + i)) {
        throw const ModFileException();
      }
    }
    final contentStart = start + _fileHead + nameLength + head.two(28);
    if (contentStart + packedSize > _listStart) throw const ModFileException();
    final content = _file.read(contentStart, packedSize);
    return utf8.decode(
      method == 0 ? content : _unpack(content, size),
      allowMalformed: true,
    );
  }

  Uint8List _unpack(Uint8List packed, int size) {
    _file.count(size);
    final filter = RawZLibFilter.inflateFilter(raw: true);
    final out = BytesBuilder(copy: false);
    filter.process(packed, 0, packed.length);
    // It comes in pieces, so this stops soon after a file that is longer than it says.
    for (
      var piece = filter.processed(end: true);
      piece != null;
      piece = filter.processed(end: true)
    ) {
      out.add(piece);
      if (out.length > size) break;
    }
    if (out.length != size) throw const ModFileException();
    return out.takeBytes();
  }
}

/// Numbers in a zip file have their lowest byte first.
extension on ByteData {
  int two(int place) => getUint16(place, Endian.little);
  int four(int place) => getUint32(place, Endian.little);
}
