import 'dart:convert';
import 'dart:typed_data';

/// What a mod says about itself to BepInEx.
typedef Plugin = ({String id, String name, String version});

/// The smallest program for .NET that holds these plugins. Real ones have much more.
Uint8List dll(
  List<Plugin> plugins, {
  String attribute = 'BepInPlugin',
  String space = 'BepInEx',
  bool isForNet = true,
  bool hasWideHeaps = false,
  int? rowsOfMembers,
  int? metadataSize,
  List<int>? blob,
  bool sharesFacts = false,
}) {
  final strings = BytesBuilder()..addByte(0);
  int string(String text) {
    final place = strings.length;
    strings
      ..add(utf8.encode(text))
      ..addByte(0);
    return place;
  }

  final blobs = BytesBuilder()..addByte(0);
  int putBlob(List<int> bytes) {
    final place = blobs.length;
    blobs
      ..add(_length(bytes.length))
      ..add(bytes);
    return place;
  }

  List<int> text(String text) {
    final bytes = utf8.encode(text);
    return [..._length(bytes.length), ...bytes];
  }

  List<int> heap(int place) => _number(place, hasWideHeaps ? 4 : 2);

  final rows = BytesBuilder()
    // The module.
    ..add(_number(0, 2))
    ..add(heap(string('mod.dll')))
    ..add([0, 0, 0, 0, 0, 0])
    // A type that is somewhere else: another one, and the attribute.
    ..add(_number(6, 2))
    ..add(heap(string('Object')))
    ..add(heap(string('System')))
    ..add(_number(6, 2))
    ..add(heap(string(attribute)))
    ..add(heap(string(space)))
    // The type with the mod in it.
    ..add(_number(0, 4))
    ..add(heap(string('Plugin')))
    ..add(heap(0))
    ..add(_number(1 << 2 | 1, 2))
    ..add(_number(1, 2))
    ..add(_number(1, 2))
    // The functions that make them.
    ..add(_number(1 << 3 | 1, 2))
    ..add(heap(string('.ctor')))
    ..add(heap(0))
    ..add(_number(2 << 3 | 1, 2))
    ..add(heap(string('.ctor')))
    ..add(heap(0))
    // An attribute that is none of BepInEx.
    ..add(_number(1 << 5 | 3, 2))
    ..add(_number(1 << 3 | 3, 2))
    ..add(heap(0));
  int? shared;
  for (final plugin in plugins) {
    final place =
        shared ??
        putBlob(
          blob ??
              [
                1,
                0,
                ...text(plugin.id),
                ...text(plugin.name),
                ...text(plugin.version),
                0,
                0,
              ],
        );
    if (sharesFacts) shared = place;
    rows
      ..add(_number(1 << 5 | 3, 2))
      ..add(_number(2 << 3 | 3, 2))
      ..add(heap(place));
  }

  final tables = BytesBuilder()
    ..add(_number(0, 4))
    ..add([2, 0, hasWideHeaps ? 5 : 0, 1])
    // Which tables there are: module, two kinds of types, members and attributes.
    ..add(_number(1 | 1 << 1 | 1 << 2 | 1 << 10 | 1 << 12, 8))
    ..add(_number(0, 8))
    ..add(_number(1, 4))
    ..add(_number(2, 4))
    ..add(_number(1, 4))
    ..add(_number(rowsOfMembers ?? 2, 4))
    ..add(_number(plugins.length + 1, 4))
    ..add(rows.takeBytes());

  final parts = {
    '#~': tables.takeBytes(),
    '#Strings': strings.takeBytes(),
    '#Blob': blobs.takeBytes(),
  };
  final version = ascii.encode('v4.0.30319\x00\x00');
  final head = BytesBuilder()
    ..add(ascii.encode('BSJB'))
    ..add([1, 0, 1, 0, 0, 0, 0, 0])
    ..add(_number(version.length, 4))
    ..add(version)
    ..add([0, 0])
    ..add(_number(parts.length, 2));
  List<int> nameOf(String name) => [
    ...ascii.encode(name),
    ...List.filled(4 - name.length % 4, 0),
  ];
  var place =
      head.length +
      parts.keys.fold<int>(0, (all, name) => all + 8 + nameOf(name).length);
  parts.forEach((name, bytes) {
    head
      ..add(_number(place, 4))
      ..add(_number(bytes.length, 4))
      ..add(nameOf(name));
    place += bytes.length;
  });
  parts.values.forEach(head.add);
  final metadata = head.takeBytes();

  const address = 0x2000;
  const start = 0x200;
  final content = BytesBuilder()
    ..add(_number(72, 4))
    ..add([2, 0, 5, 0])
    ..add(_number(address + 72, 4))
    ..add(_number(metadataSize ?? metadata.length, 4))
    ..add(List.filled(72 - 16, 0))
    ..add(metadata);

  final out = BytesBuilder()
    ..add(ascii.encode('MZ'))
    ..add(List.filled(58, 0))
    ..add(_number(64, 4))
    ..add([0x50, 0x45, 0, 0])
    ..add(_number(0x14C, 2))
    ..add(_number(1, 2))
    ..add(List.filled(12, 0))
    ..add(_number(224, 2))
    ..add(_number(0x2102, 2))
    ..add(_number(0x10B, 2))
    ..add(List.filled(90, 0))
    ..add(_number(16, 4))
    ..add(List.filled(14 * 8, 0))
    ..add(_number(isForNet ? address : 0, 4))
    ..add(_number(isForNet ? 72 : 0, 4))
    ..add(List.filled(8, 0))
    ..add(ascii.encode('.text\x00\x00\x00'))
    ..add(_number(content.length, 4))
    ..add(_number(address, 4))
    ..add(_number(content.length, 4))
    ..add(_number(start, 4))
    ..add(List.filled(16, 0));
  out
    ..add(List.filled(start - out.length, 0))
    ..add(content.takeBytes());
  return out.takeBytes();
}

List<int> _number(int number, int size) => [
  for (var i = 0; i < size; i++) (number >> (8 * i)) & 0xFF,
];

List<int> _length(int length) => length < 0x80
    ? [length]
    : length < 0x4000
    ? [0x80 | length >> 8, length & 0xFF]
    : [
        0xC0 | length >> 24,
        length >> 16 & 0xFF,
        length >> 8 & 0xFF,
        length & 0xFF,
      ];
