import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One file in a zip made for a test. What is not given is right. The rest lies.
class ZipEntry {
  ZipEntry(
    this.name, {
    List<int>? data,
    this.nameBytes,
    this.localName,
    this.method = 8,
    this.flags = 0x800,
    this.size,
    this.packedSize,
    this.localSize,
    this.crc,
    this.attributes = 0,
    this.extra = const [],
    this.offset,
    this.packed,
  }) : data = data ?? utf8.encode('what is in $name');

  ZipEntry.folder(String name) : this(name, data: const [], method: 0);

  final String name;
  final List<int> data;
  final List<int>? nameBytes;
  final String? localName;
  final int method;
  final int flags;

  /// What the zip says, also when it is not so. [localSize] only where the file starts.
  final int? size;
  final int? packedSize;
  final int? localSize;
  final int? crc;

  /// The upper half are the rights and the kind of a file on Linux.
  final int attributes;
  final List<int> extra;
  final int? offset;
  final List<int>? packed;
}

/// Python made it with `zlib.crc32(b"what is in a.txt")` and so on. Here it is counted bit by
/// bit, so that it shares nothing with the code under test.
int slowCrc(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = crc.isOdd ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

Uint8List zip(
  List<ZipEntry> entries, {
  List<int> before = const [],
  List<int> beforeDirectory = const [],
  List<int> after = const [],
  int? count,
}) {
  final out = BytesBuilder()..add(before);
  final directory = BytesBuilder();
  for (final entry in entries) {
    final name = entry.nameBytes ?? utf8.encode(entry.name);
    final localName = switch (entry.localName) {
      final other? => utf8.encode(other),
      null => name,
    };
    final packed =
        entry.packed ??
        (entry.method == 8
            ? ZLibEncoder(raw: true).convert(entry.data)
            : entry.data);
    final crc = entry.crc ?? slowCrc(entry.data);
    final size = entry.size ?? entry.data.length;
    final packedSize = entry.packedSize ?? packed.length;
    final offset = entry.offset ?? out.length;

    List<int> shared(int size) => [
      ..._two(20),
      ..._two(entry.flags),
      ..._two(entry.method),
      ..._four(0x5C210000),
      ..._four(crc),
      ..._four(packedSize),
      ..._four(size),
    ];

    out
      ..add(_four(0x04034B50))
      ..add(shared(entry.localSize ?? size))
      ..add(_two(localName.length))
      ..add(_two(entry.extra.length))
      ..add(localName)
      ..add(entry.extra)
      ..add(packed);
    directory
      ..add(_four(0x02014B50))
      ..add(_two(0x0314))
      ..add(shared(size))
      ..add(_two(name.length))
      ..add(_two(entry.extra.length))
      ..add(_two(0))
      ..add(_two(0))
      ..add(_two(0))
      ..add(_four(entry.attributes))
      ..add(_four(offset))
      ..add(name)
      ..add(entry.extra);
  }
  out.add(beforeDirectory);
  final start = out.length;
  final length = directory.length;
  out
    ..add(directory.takeBytes())
    ..add(_four(0x06054B50))
    ..add(_two(0))
    ..add(_two(0))
    ..add(_two(count ?? entries.length))
    ..add(_two(count ?? entries.length))
    ..add(_four(length))
    ..add(_four(start))
    ..add(_two(after.length))
    ..add(after);
  return out.takeBytes();
}

List<int> _two(int number) => [number & 0xFF, (number >> 8) & 0xFF];

List<int> _four(int number) => [..._two(number), ..._two(number >> 16)];
