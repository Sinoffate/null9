import 'dart:convert';
import 'dart:typed_data';

/// The parts of a PNG file, to put a changed one together.
typedef PngPart = (String kind, List<int> data);

List<PngPart> partsOf(Uint8List file) {
  final data = ByteData.sublistView(file);
  final parts = <PngPart>[];
  for (var at = 8; at < file.length;) {
    final size = data.getUint32(at);
    parts.add((
      ascii.decode(file.sublist(at + 4, at + 8)),
      file.sublist(at + 8, at + 8 + size),
    ));
    at += size + 12;
  }
  return parts;
}

Uint8List fileOf(List<PngPart> parts) {
  final file = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void number(int value) =>
      file.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
  for (final (kind, data) in parts) {
    final body = [...ascii.encode(kind), ...data];
    number(data.length);
    file.add(body);
    number(_checksum(body));
  }
  return file.takeBytes();
}

int _checksum(List<int> bytes) {
  var sum = 0xFFFFFFFF;
  for (final byte in bytes) {
    sum ^= byte;
    for (var i = 0; i < 8; i++) {
      sum = sum.isOdd ? 0xEDB88320 ^ (sum >> 1) : sum >> 1;
    }
  }
  return sum ^ 0xFFFFFFFF;
}
