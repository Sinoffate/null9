import 'dart:convert';
import 'dart:typed_data';

/// Messages as games send them.
Uint8List frame(int kind, Object? body) => frameOf(kind, jsonEncode(body));

/// A list in a list in a list, too deep for [jsonEncode] from a few thousand on.
String nested(int depth) => '[' * depth + ']' * depth;

Uint8List frameOf(int kind, String json) {
  final bytes = utf8.encode(json);
  final head = ByteData(8)
    ..setUint32(0, kind, Endian.little)
    ..setUint32(4, bytes.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...bytes]);
}

final hello = frame(0, {'v': 1, 'client_id': '1234'});

Uint8List setActivity(Map<String, Object?>? activity) => frame(1, {
  'cmd': 'SET_ACTIVITY',
  'nonce': 'n1',
  // Nobody should believe this number.
  'args': {'pid': 1, 'activity': activity},
});

/// The kind and content of each message in [bytes].
List<(int, Object?)> readFrames(Uint8List bytes) {
  final frames = <(int, Object?)>[];
  var at = 0;
  while (at < bytes.length) {
    final head = ByteData.sublistView(bytes, at, at + 8);
    final end = at + 8 + head.getUint32(4, Endian.little);
    final body = utf8.decode(Uint8List.sublistView(bytes, at + 8, end));
    frames.add((head.getUint32(0, Endian.little), jsonDecode(body)));
    at = end;
  }
  return frames;
}
