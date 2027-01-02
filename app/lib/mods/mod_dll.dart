import 'dart:convert';
import 'dart:typed_data';

import 'mod_list.dart';

/// What a mod says about itself to BepInEx, with `[BepInPlugin(id, name, version)]`.
typedef PluginFacts = ({String id, String? name, String? version});

/// The mods in a program for .NET. None if it is another kind of program, or holds no mod.
/// Throws a [ModFileException] if it is damaged.
///
/// A program for .NET has tables that describe it, laid out as in the standard ECMA-335,
/// part II, chapters 22 to 25. This reads only the few that lead to the facts, and never
/// runs anything.
List<PluginFacts> pluginsIn(ModFile file) {
  final metadata = _metadataOf(file);
  return metadata == null ? const [] : _Tables(file, metadata).plugins();
}

/// Finds the tables in the file.
ByteData? _metadataOf(ModFile file) {
  ByteData view(int place, int size) =>
      ByteData.sublistView(file.read(place, size));

  final dos = view(0, 64);
  if (dos.two(0) != 0x5A4D) throw const ModFileException();
  final start = dos.four(60);
  final head = view(start, 24);
  if (head.four(0) != 0x4550) throw const ModFileException();
  final sectionCount = head.two(6);
  final optional = view(start + 24, head.two(20));
  // Where the list of directories starts, for 32 and 64 bits.
  final directories = switch (optional.two(0)) {
    0x10B => 96,
    0x20B => 112,
    _ => throw const ModFileException(),
  };
  const forNet = 14;
  if (optional.four(directories - 4) <= forNet) return null;
  final address = optional.four(directories + forNet * 8);
  if (address == 0) return null;

  final sections = view(start + 24 + optional.lengthInBytes, sectionCount * 40);
  int placeOf(int address) {
    for (var i = 0; i < sectionCount; i++) {
      final from = sections.four(i * 40 + 12);
      final size = sections.four(i * 40 + 16);
      if (address >= from && address < from + size) {
        return address - from + sections.four(i * 40 + 20);
      }
    }
    throw const ModFileException();
  }

  final about = view(placeOf(address), 16);
  final size = about.four(12);
  if (size > file.limits.oneList) throw const ModFileException();
  return view(placeOf(about.four(8)), size);
}

/// The numbers of the tables, as in the standard.
const _typeRef = 0x01;
const _memberRef = 0x0A;
const _attribute = 0x0C;

/// In bytes. Far more than is shown of a name.
const _longestText = 4096;

class _Tables {
  _Tables(this._file, this._all) {
    if (_all.four(0) != 0x424A5342) throw const ModFileException();
    var place = 16 + _all.four(12);
    final count = _all.two(place + 2);
    place += 4;
    final parts = <String, ByteData>{};
    for (var i = 0; i < count; i++) {
      final name = _textAt(_all, place + 8);
      parts[name] = _all.part(_all.four(place), _all.four(place + 4));
      // The name ends with a zero, and fills up to four bytes.
      place += 8 + (name.length ~/ 4 + 1) * 4;
    }
    _strings = parts['#Strings'] ?? ByteData(0);
    _blobs = parts['#Blob'] ?? ByteData(0);
    final tables = parts['#~'] ?? parts['#-'];
    if (tables == null) throw const ModFileException();
    _findTables(tables);
  }

  final ModFile _file;
  final ByteData _all;
  late final ByteData _strings;
  late final ByteData _blobs;
  final _rows = List.filled(64, 0);

  /// The tables up to the one with the attributes, and how long a row is in each.
  final _table = <int, ByteData>{};
  final _rowSize = <int, int>{};
  late final int _stringSize;
  late final int _blobSize;

  void _findTables(ByteData tables) {
    final sizes = tables.one(6);
    _stringSize = sizes & 1 != 0 ? 4 : 2;
    final idSize = sizes & 2 != 0 ? 4 : 2;
    _blobSize = sizes & 4 != 0 ? 4 : 2;
    var place = 24;
    for (var i = 0; i < 64; i++) {
      if (tables.four(i < 32 ? 8 : 12) >> (i % 32) & 1 != 0) {
        _rows[i] = tables.four(place);
        place += 4;
      }
    }
    // Some programs have four more bytes here.
    if (sizes & 0x40 != 0) place += 4;

    final text = _stringSize;
    final blob = _blobSize;
    final type = _refSize(2, const [0x02, 0x01, 0x1B]);
    int row(int table) => _refSize(0, [table]);
    final rowSizes = [
      2 + text + 3 * idSize,
      _refSize(2, const [0x00, 0x1A, 0x23, 0x01]) + 2 * text,
      4 + 2 * text + type + row(0x04) + row(0x06),
      row(0x04),
      2 + text + blob,
      row(0x06),
      8 + text + blob + row(0x08),
      row(0x08),
      4 + text,
      row(0x02) + type,
      _memberParentSize + text + blob,
      2 + _refSize(2, const [0x04, 0x08, 0x17]) + blob,
      _attributeParentSize + _attributeTypeSize + blob,
    ];
    for (final (table, size) in rowSizes.indexed) {
      _rowSize[table] = size;
      _table[table] = tables.part(place, size * _rows[table]);
      place += size * _rows[table];
    }
  }

  int get _memberParentSize =>
      _refSize(3, const [0x02, 0x01, 0x1A, 0x06, 0x1B]);
  int get _attributeTypeSize => _refSize(3, const [0x06, 0x0A]);
  int get _attributeParentSize => _refSize(5, const [
    0x06, 0x04, 0x01, 0x02, 0x08, 0x09, 0x0A, 0x00, 0x0E, 0x17, 0x14, //
    0x11, 0x1A, 0x1B, 0x20, 0x23, 0x26, 0x27, 0x28, 0x2A, 0x2C, 0x2B,
  ]);

  /// A number that leads to a row in one of [tables], and says in its lowest [bits] in
  /// which. It is longer if one of them has many rows.
  int _refSize(int bits, List<int> tables) =>
      tables.any((table) => _rows[table] >= 1 << (16 - bits)) ? 4 : 2;

  /// The row with this number. They count from 1.
  ByteData _row(int table, int number) {
    final size = _rowSize[table]!;
    if (number < 1) throw const ModFileException();
    return _table[table]!.part((number - 1) * size, size);
  }

  List<PluginFacts> plugins() {
    final found = <PluginFacts>[];
    for (var i = 1; i <= _rows[_attribute]; i++) {
      final row = _row(_attribute, i);
      if (!_isPlugin(row.number(_attributeParentSize, _attributeTypeSize))) {
        continue;
      }
      if (found.length == _file.limits.mods) throw const ModFileException();
      found.add(
        _facts(
          row.number(_attributeParentSize + _attributeTypeSize, _blobSize),
        ),
      );
    }
    return found;
  }

  /// Many attributes can have the same maker, so each answer is kept.
  final _plugins = <int, bool>{};

  /// Whether the function that makes an attribute belongs to BepInEx's own.
  bool _isPlugin(int maker) => _plugins[maker] ??= _makesPlugin(maker);

  bool _makesPlugin(int maker) {
    const inMemberRef = 3;
    const inTypeRef = 1;
    if (maker & 7 != inMemberRef) return false;
    final parent = _row(_memberRef, maker >> 3).number(0, _memberParentSize);
    if (parent & 7 != inTypeRef) return false;
    final type = _row(_typeRef, parent >> 3);
    final name = _rowSize[_typeRef]! - 2 * _stringSize;
    return _isString(type.number(name, _stringSize), 'BepInPlugin') &&
        _isString(type.number(name + _stringSize, _stringSize), 'BepInEx');
  }

  /// Stops at the first byte that differs, because a file can ask for this very often.
  bool _isString(int place, String text) {
    for (var i = 0; i < text.length; i++) {
      if (_strings.one(place + i) != text.codeUnitAt(i)) return false;
    }
    return _strings.one(place + text.length) == 0;
  }

  PluginFacts _facts(int place) {
    final (size, start) = _length(_blobs, place);
    final blob = _blobs.part(start, size);
    if (blob.two(0) != 1) throw const ModFileException();
    var next = 2;
    String? text() {
      if (blob.one(next) == 0xFF) {
        next++;
        return null;
      }
      final (size, start) = _length(blob, next);
      next = start + size;
      final bytes = Uint8List.sublistView(blob.part(start, size));
      // Many rows can point to the same long text, so it is cut, and counts each time.
      final cut = bytes.length > _longestText ? _longestText : bytes.length;
      _file.count(cut);
      return utf8.decode(
        Uint8List.sublistView(bytes, 0, cut),
        allowMalformed: true,
      );
    }

    final id = text();
    if (id == null) throw const ModFileException();
    return (id: id, name: text(), version: text());
  }
}

/// A length of one, two or four bytes, and the place after it.
(int, int) _length(ByteData data, int place) {
  final first = data.one(place);
  if (first & 0x80 == 0) return (first, place + 1);
  if (first & 0x40 == 0) {
    return ((first & 0x3F) << 8 | data.one(place + 1), place + 2);
  }
  return (
    (first & 0x1F) << 24 |
        data.one(place + 1) << 16 |
        data.one(place + 2) << 8 |
        data.one(place + 3),
    place + 4,
  );
}

/// A short name that ends with a zero. A longer one is none that this looks for.
String _textAt(ByteData data, int place) {
  const longest = 64;
  final bytes = <int>[];
  for (var i = place; bytes.length < longest; i++) {
    final byte = data.one(i);
    if (byte == 0) break;
    bytes.add(byte);
  }
  return latin1.decode(bytes);
}

/// Numbers have their lowest byte first. Whatever is outside throws a [ModFileException].
extension on ByteData {
  ByteData part(int place, int size) {
    if (place < 0 || size < 0 || place + size > lengthInBytes) {
      throw const ModFileException();
    }
    return ByteData.sublistView(this, place, place + size);
  }

  int one(int place) => part(place, 1).getUint8(0);
  int two(int place) => part(place, 2).getUint16(0, Endian.little);
  int four(int place) => part(place, 4).getUint32(0, Endian.little);
  int number(int place, int size) => size == 2 ? two(place) : four(place);
}
