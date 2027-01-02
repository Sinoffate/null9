import 'dart:io';
import 'dart:typed_data';

/// Where to join a game server, after checking what the host wrote.
///
/// The app hands this to another program, so nothing but a host and a port gets through,
/// and never one that leads back to this device.
class GameAddress {
  const GameAddress._(this.host, this.port, this._numeric);

  final String host;
  final int port;
  final InternetAddress? _numeric;

  /// Null if [text] is anything but a host and a port.
  static GameAddress? parse(String? text) {
    if (text == null || text.length > 260) return null;
    final match = _shape.firstMatch(text);
    if (match == null) return null;
    final port = int.parse(match[3]!);
    if (port < 1 || port > 65535) return null;
    final host = match[1] ?? match[2]!;
    final numeric = InternetAddress.tryParse(host);
    if (numeric == null) {
      if (match[1] != null || !_isName(host)) return null;
    } else if (!_mayOpen(numeric)) {
      return null;
    }
    return GameAddress._(host, port, numeric);
  }

  /// An address in brackets, or a name or an address without them, and a port.
  static final _shape = RegExp(
    r'^(?:\[([0-9a-fA-F:.]+)\]|([0-9a-zA-Z._-]+)):([0-9]{1,5})$',
  );
  static final _label = RegExp(
    r'^[a-zA-Z0-9_](?:[a-zA-Z0-9_-]{0,61}[a-zA-Z0-9_])?$',
  );

  /// Names that end in a number are other ways to write a numeric address, such as 127.1.
  static final _numberAtEnd = RegExp(r'(?:^|\.)(?:[0-9]+|0[xX][0-9a-fA-F]*)$');

  static bool _isName(String host) =>
      host.length <= 253 &&
      host.split('.').every(_label.hasMatch) &&
      !_numberAtEnd.hasMatch(host) &&
      host.toLowerCase().split('.').last != 'localhost';

  /// Whether [address] can be another machine.
  static bool _mayOpen(InternetAddress address) {
    final bytes = _inner(address.rawAddress);
    if (bytes.length == 4) {
      return bytes[0] != 0 && bytes[0] != 127 && bytes[0] < 224;
    }
    // Also leaves out ::1 and the address for "any".
    return bytes[0] != 0xff && bytes.take(12).any((byte) => byte != 0);
  }

  /// The IPv4 address that an IPv6 address stands for, or the same bytes.
  static Uint8List _inner(Uint8List bytes) {
    if (bytes.length != 16) return bytes;
    bool startsWith(List<int> start) =>
        Iterable<int>.generate(12)
            .every((n) => bytes[n] == (n < start.length ? start[n] : 0));
    const mapped = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff];
    const translated = [0, 0x64, 0xff, 0x9b];
    return startsWith(mapped) || startsWith(translated)
        ? Uint8List.sublistView(bytes, 12)
        : bytes;
  }

  /// Whether Steam can get it. In its links there is no way to write an IPv6 address.
  bool get canOpenInSteam => _numeric?.type != InternetAddressType.IPv6;

  /// The link that opens it in Steam, or null if the name leads nowhere or back here. This
  /// is when a name is looked up, so call it only when the person wants to join.
  Future<Uri?> steamLink(
    Future<List<InternetAddress>> Function(String host) lookUp,
  ) async {
    final found = _numeric == null ? await lookUp(host) : [_numeric];
    // One name for several places could still lead here.
    if (!found.every(_mayOpen)) return null;
    final address = found
        .where((address) => address.type == InternetAddressType.IPv4)
        .firstOrNull;
    return address == null
        ? null
        : Uri.parse('steam://connect/${address.address}:$port');
  }

  @override
  String toString() => _numeric?.type == InternetAddressType.IPv6
      ? '[$host]:$port'
      : '$host:$port';
}
