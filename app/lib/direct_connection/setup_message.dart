import 'dart:convert';
import 'dart:io';

/// One of our network addresses, or one of theirs, as the media library writes it.
typedef Address = ({String line, String? part, int? place});

/// What two devices tell each other, through the server, to connect directly. The server
/// could have written any of it, so nothing here is trusted. See
/// `docs/direct-connections.md`.
sealed class SetupMessage {
  const SetupMessage();

  /// The most characters that the server passes on.
  static const longest = 16 * 1024;

  /// More addresses than any device has. Each costs us packets to try.
  static const mostAddresses = 40;

  /// Null for something broken, or from a newer app.
  static SetupMessage? read(String data) {
    if (data.length > longest) return null;
    try {
      final json = jsonDecode(data);
      if (json is! Map || json['v'] != 1) return null;
      return switch (json) {
        {'offer': final String text} when _carriesOnlyData(text) => Offer(text),
        {'answer': final String text} when _carriesOnlyData(text) => Answer(
          text,
        ),
        {'addresses': final List<dynamic> all}
            when all.length <= mostAddresses =>
          Addresses([for (final one in all) _address(one)]),
        {'end': true} => const End(),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  String write() => jsonEncode({'v': 1, ..._fields});

  Map<String, Object?> get _fields;

  /// Sound and pictures would need their encryption first, so a connection for sealed
  /// bytes never takes any.
  static bool _carriesOnlyData(String description) {
    final lines = const LineSplitter().convert(description);
    final parts = lines.where((line) => line.startsWith('m=')).toList();
    return parts.length == 1 &&
        parts.single.startsWith('m=application ') &&
        lines
            .where((line) => line.startsWith('a=candidate'))
            .every((line) => hasPlainAddress(line.substring(2))) &&
        lines
            .where((line) => line.startsWith('c='))
            .every((line) => _isPlain(line.split(' ').last));
  }

  /// Whether [line] names an address in numbers. For a name, the media library would ask a
  /// name server, which is somebody outside.
  static bool hasPlainAddress(String line) {
    final fields = line.split(' ');
    return line.startsWith('candidate:') &&
        !line.contains(RegExp(r'[\r\n]')) &&
        fields.length >= 8 &&
        _isPlain(fields[4]) &&
        // The address behind it, if it has one.
        !fields.indexed.any(
          (one) =>
              one.$2 == 'raddr' &&
              !_isPlain(fields.elementAtOrNull(one.$1 + 1) ?? ''),
        );
  }

  static bool _isPlain(String address) =>
      InternetAddress.tryParse(address) != null;

  static Address _address(Object? json) => switch (json) {
    {
      'line': final String line,
      'part': final String? part,
      'place': final int? place,
    }
        when hasPlainAddress(line) =>
      (line: line, part: part, place: place),
    _ => throw const FormatException('Not an address.'),
  };
}

/// Asks for a connection, or for a new way when the old one broke.
class Offer extends SetupMessage {
  const Offer(this.description);

  final String description;

  @override
  Map<String, Object?> get _fields => {'offer': description};
}

class Answer extends SetupMessage {
  const Answer(this.description);

  final String description;

  @override
  Map<String, Object?> get _fields => {'answer': description};
}

/// Where a device may be reached.
class Addresses extends SetupMessage {
  const Addresses(this.all);

  final List<Address> all;

  @override
  Map<String, Object?> get _fields => {
    'addresses': [
      for (final one in all)
        {'line': one.line, 'part': one.part, 'place': one.place},
    ],
  };
}

/// The other device closed the connection.
class End extends SetupMessage {
  const End();

  @override
  Map<String, Object?> get _fields => const {'end': true};
}
