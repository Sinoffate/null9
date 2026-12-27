import 'dart:convert';
import 'dart:typed_data';

/// Something in a message is missing or is not what it should be.
class Unreadable implements Exception {}

/// Reads what the Null9 server sent, and throws [Unreadable] when it can't.
extension KeyMessage on Map<String, Object?> {
  T _get<T>(String name) {
    final value = this[name];
    return value is T ? value : throw Unreadable();
  }

  String text(String name) => _get(name);
  int number(String name) => _get(name);
  Uint8List bytes(String name) => _decode(_get<String>(name));
  List<Uint8List> list(String name) => [
    for (final item in _get<List<Object?>>(name))
      item is String ? _decode(item) : throw Unreadable(),
  ];

  static Uint8List _decode(String text) {
    try {
      return base64Decode(text);
    } on FormatException {
      throw Unreadable();
    }
  }
}
