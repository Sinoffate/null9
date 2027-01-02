import 'dart:math';

/// A new random UUID, for something that the server then knows by it.
String randomId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  return idOf(bytes);
}

/// 16 bytes in the form that ids have here.
String idOf(List<int> bytes) {
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return [
    for (final (from, to) in const [(0, 4), (4, 6), (6, 8), (8, 10), (10, 16)])
      hex.sublist(from, to).join(),
  ].join('-');
}
