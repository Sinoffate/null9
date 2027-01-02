import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'mod_list.dart';
import 'version_numbers.dart';

/// The mods for Terraria that are turned on in tModLoader, from its folder "Mods" and from
/// its folders in Steam's [workshop]. Those that say that they matter on one side only, or
/// that it does not matter who has them, are left out. Of several versions of a mod, it
/// takes the newest, as tModLoader does.
///
/// It only reads, and only the head of each mod, its `Info`, and `enabled.json`. Null if
/// [folder] can't be read. Slow enough to run outside the main isolate.
ModList? readTerrariaMods(
  String folder, {
  List<String> workshop = const [],
  ModLimits limits = const ModLimits(),
}) {
  final places = <ModPlace>[];
  try {
    for (final entry in Directory(folder).listSync()) {
      if (entry.path.toLowerCase().endsWith('.tmod')) {
        places.add((entry: entry.path, file: entry.path));
      }
    }
  } on FileSystemException {
    return null;
  }
  var isAll = true;
  for (final place in workshop) {
    final found = findModFiles(place, '.tmod');
    if (found == null) {
      // Whoever has no mods from there has no such folder.
      isAll = isAll && !Directory(place).existsSync();
      continue;
    }
    places.addAll(found.files);
    isAll = isAll && found.isAll;
  }

  final sides = <Mod, int>{};
  final found = readModFiles(
    places,
    limits: limits,
    modsIn: (file) {
      final (mod, side) = _TmodReader(file).read();
      sides[mod] = side;
      return [mod];
    },
  );
  final on = _turnedOn(p.join(folder, _listName), limits);
  final newest = <String, Mod>{};
  for (final mod in found.mods) {
    if (!(on?.contains(mod.id) ?? false)) continue;
    final other = newest[mod.id];
    if (other == null ||
        isNewer(
          versionNumbers(mod.version!)!,
          versionNumbers(other.version!)!,
        )) {
      newest[mod.id] = mod;
    }
  }
  return ModList(
    mods: newest.values.where((mod) => !_oneSided.contains(sides[mod])),
    unread: [...found.unread, if (on == null) _listName],
    isComplete: found.isComplete && isAll,
  );
}

const _listName = 'enabled.json';

/// Only for the player, only for the server, and for whoever wants it.
const _oneSided = {1, 2, 3};

/// The mods that are on. None if there is no such file, and null if it is broken.
Set<String>? _turnedOn(String path, ModLimits limits) {
  try {
    final text = readModText(path, limits);
    if (text == null) return const {};
    if (jsonDecode(text) case final List<Object?> names) {
      return {
        for (final name in names)
          // The same cleaning as for the mods themselves.
          if (name is String) ?Mod.from(id: name)?.id,
      };
    }
  } on ModFileException {
    // Told below.
  } on FormatException {
    // Told below.
  }
  return null;
}

/// Texts can have colors and pictures of items in them.
final _color = RegExp(r'\[c/[0-9a-fA-F]{1,8}:([^\[\]]*)\]');
final _item = RegExp(r'\[[a-z]{1,12}(/[^:\[\]]*)?:[^\[\]]*\]');

/// Reads a file of tModLoader, which C# wrote: a head, a list of files, and the files one
/// after the other.
class _TmodReader {
  _TmodReader(this._file);

  final ModFile _file;

  /// The mod, and the number for the side on which it matters.
  (Mod, int) read() {
    final head = _Bytes.ofFile(_file);
    if (latin1.decode(head.take(4)) != 'TMOD') throw const ModFileException();
    // The version of tModLoader.
    head.text();
    // A checksum, a signature, and the length of the rest.
    head.take(20 + 256 + 4);
    final id = head.text();
    final numbers = versionNumbers(head.text());

    final facts = _facts(_info(head));
    final title =
        facts.texts['displayName.en-US'] ??
        facts.texts['displayName'] ??
        facts.texts.entries
            .where((fact) => fact.key.startsWith('displayName.'))
            .firstOrNull
            ?.value;
    final mod = numbers == null
        ? null
        : Mod.from(
            id: id,
            name: title == null ? null : _plain(title),
            version: numbers.join('.'),
          );
    if (mod == null) throw const ModFileException();
    return (mod, facts.side);
  }

  /// Finds the file "Info" in the list, and unpacks it.
  Uint8List _info(_Bytes head) {
    final count = head.number();
    var place = 0;
    ({int place, int size, int packedSize})? info;
    for (var i = 0; i < count; i++) {
      final name = head.text();
      final size = head.number();
      final packedSize = head.number();
      if (name == 'Info') {
        info = (place: place, size: size, packedSize: packedSize);
      }
      place += packedSize;
    }
    final longest = _file.limits.oneText;
    if (info == null || info.size > longest || info.packedSize > longest) {
      throw const ModFileException();
    }
    final bytes = _file.read(head.place + info.place, info.packedSize);
    return info.size == info.packedSize
        ? bytes
        : _file.unpack(bytes, info.size);
  }

  ({Map<String, String> texts, int side}) _facts(Uint8List info) {
    final bytes = _Bytes(info);
    final texts = <String, String>{};
    var side = 0;
    while (true) {
      final fact = bytes.text();
      switch (fact) {
        case 'dllReferences' ||
            'modReferences' ||
            'weakReferences' ||
            'sortAfter' ||
            'sortBefore':
          while (bytes.text().isNotEmpty) {}
        case 'noCompile' ||
            '!playableOnPreview' ||
            'translationMod' ||
            '!hideCode' ||
            '!hideResources' ||
            'includeSource' ||
            'includePDB' ||
            'beta':
          break;
        case 'side':
          side = bytes.take(1).single;
        case 'author' ||
            'version' ||
            'homepage' ||
            'description' ||
            'eacPath' ||
            'modSource' ||
            'buildVersion':
          bytes.text();
        case _ when fact.startsWith('displayName'):
          texts[fact] = bytes.text();
        // The end, or something newer. What follows it can't be told apart.
        case _:
          return (texts: texts, side: side);
      }
    }
  }
}

/// A title is short. Cutting it first keeps the patterns quick.
String _plain(String title) =>
    (title.length > 500 ? title.substring(0, 500) : title)
        .replaceAllMapped(_color, (match) => match[1]!)
        .replaceAll(_item, '');

/// Takes one piece after the other from some bytes or a file. Throws a [ModFileException] at
/// the end.
class _Bytes {
  _Bytes(this._bytes) : _file = null;
  _Bytes.ofFile(ModFile this._file) : _bytes = Uint8List(0);

  static const _pieceSize = 1 << 16;

  final ModFile? _file;
  Uint8List _bytes;

  /// Where [_bytes] starts in the file.
  var _start = 0;
  var _place = 0;

  /// The place in the file of what comes next.
  int get place => _start + _place;

  Uint8List take(int length) {
    if (_place + length > _bytes.length) _readMore(length);
    final taken = Uint8List.sublistView(_bytes, _place, _place + length);
    _place += length;
    return taken;
  }

  void _readMore(int length) {
    final file = _file;
    if (file == null || place + length > file.limits.oneList) {
      throw const ModFileException();
    }
    final start = place;
    final left = file.length - start;
    final size = length > _pieceSize ? length : _pieceSize;
    if (length > left) throw const ModFileException();
    _bytes = file.read(start, size > left ? left : size);
    _start = start;
    _place = 0;
  }

  int number() {
    final number = ByteData.sublistView(take(4)).getInt32(0, Endian.little);
    if (number < 0) throw const ModFileException();
    return number;
  }

  /// Its length comes first, seven bits at a time.
  String text() {
    var length = 0;
    for (var shift = 0; ; shift += 7) {
      if (shift > 28) throw const ModFileException();
      final byte = take(1).single;
      length |= (byte & 0x7F) << shift;
      if (byte < 0x80) break;
    }
    return utf8.decode(take(length), allowMalformed: true);
  }
}
