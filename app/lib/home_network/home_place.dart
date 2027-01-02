import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Where a server stands in a home network. Only a hint where to ask: whoever answers there
/// must have the certificate of the server's name.
@immutable
class HomePlace {
  const HomePlace(this.address, this.port);

  /// Reads what someone typed, such as `192.168.1.20` or `192.168.1.20:18443`. Throws a
  /// [FormatException] with a message for them if it can't be used.
  factory HomePlace.parse(String typed, {String? port}) {
    final text = typed.trim();
    final match = _withPort.firstMatch(text);
    return HomePlace._checked(
      match == null ? text : match[1] ?? match[2]!,
      int.tryParse(match?[3] ?? port?.trim() ?? '443') ?? 0,
    );
  }

  factory HomePlace.fromJson(Map<String, Object?> json) =>
      HomePlace._checked(json['address'] as String, json['port'] as int);

  factory HomePlace._checked(String address, int port) {
    final found = InternetAddress.tryParse(address);
    if (found == null || !_isPrivate(found)) {
      throw const FormatException(
        'Enter the address in the home network, like 192.168.1.20.',
      );
    }
    if (port < 1 || port > 65535) {
      throw const FormatException('The port is a number from 1 to 65535.');
    }
    return HomePlace(found, port);
  }

  static final _withPort = RegExp(r'^(?:([0-9.]+)|\[(.+)\]):([0-9]{1,5})$');

  /// Whether an address leads nowhere from outside. The server asks for the same.
  static bool _isPrivate(InternetAddress address) {
    final [a, b, ...] = address.rawAddress;
    return switch (address.type) {
      InternetAddressType.IPv4 =>
        a == 10 ||
            a == 172 && b & 0xf0 == 16 ||
            a == 192 && b == 168 ||
            a == 169 && b == 254 ||
            a == 100 && b & 0xc0 == 64,
      InternetAddressType.IPv6 => a & 0xfe == 0xfc,
      _ => false,
    };
  }

  final InternetAddress address;
  final int port;

  Map<String, Object> toJson() => {'address': address.address, 'port': port};

  @override
  bool operator ==(Object other) =>
      other is HomePlace &&
      listEquals(other.address.rawAddress, address.rawAddress) &&
      other.port == port;

  @override
  int get hashCode => Object.hash(Object.hashAll(address.rawAddress), port);

  /// As [HomePlace.parse] reads it, and the share part too.
  @override
  String toString() => address.type == InternetAddressType.IPv6
      ? '[${address.address}]:$port'
      : '${address.address}:$port';
}

/// What a device keeps about a server in its home network.
typedef KeptPlace = ({HomePlace place, DateTime? certificateEnds});

KeptPlace? readKeptPlace(String? text) {
  if (text == null) return null;
  try {
    final json = jsonDecode(text) as Map<String, Object?>;
    return (
      place: HomePlace.fromJson(json),
      certificateEnds: switch (json['certificate_ends']) {
        final String at => DateTime.parse(at),
        _ => null,
      },
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

String writeKeptPlace(KeptPlace kept) => jsonEncode({
  ...kept.place.toJson(),
  'certificate_ends': ?kept.certificateEnds?.toUtc().toIso8601String(),
});
