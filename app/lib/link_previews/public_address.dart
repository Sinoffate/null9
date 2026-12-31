import 'dart:io';
import 'dart:typed_data';

/// Whether [address] belongs to the public internet. Everything that is set aside for homes,
/// companies, this device, tests or many receivers at once does not.
///
/// See <https://www.iana.org/assignments/iana-ipv4-special-registry> and
/// <https://www.iana.org/assignments/iana-ipv6-special-registry>.
bool isPublicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 4) return _isPublic4(bytes);
  if (bytes.length != 16) return false;
  // Networks without IPv4 reach it through these.
  for (final prefix in _ipv4Inside) {
    if (_startsWith(bytes, prefix, 96)) return _isPublic4(bytes.sublist(12));
  }
  return _startsWith(bytes, const [0x20], 3) &&
      !_notPublic6.any((range) => _startsWith(bytes, range.$1, range.$2));
}

/// Whether [address] is in the network that this device is in, going by its [own]
/// addresses. With IPv6, the devices of a home have public addresses. A few networks have
/// public IPv4 ones too, and nothing here tells their size, so this takes the usual one.
bool isNearby(InternetAddress address, List<InternetAddress> own) =>
    own.any((mine) {
      final (one, other) = (address.rawAddress, mine.rawAddress);
      return one.length == other.length &&
          _startsWith(one, other, one.length == 4 ? 24 : 64);
    });

bool _isPublic4(Uint8List bytes) =>
    !_notPublic4.any((range) => _startsWith(bytes, range.$1, range.$2));

const _notPublic4 = [
  ([0], 8),
  ([10], 8),
  // Shared by the customers of a provider.
  ([100, 64], 10),
  ([127], 8),
  // Also where a rented server finds its secrets.
  ([169, 254], 16),
  ([172, 16], 12),
  ([192, 0, 0], 24),
  ([192, 0, 2], 24),
  ([192, 88, 99], 24),
  ([192, 168], 16),
  ([198, 18], 15),
  ([198, 51, 100], 24),
  ([203, 0, 113], 24),
  // Many receivers, reserved, and everyone.
  ([224], 3),
];

const _ipv4Inside = [
  [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF],
  [0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0],
];

/// Within 2000::/3, outside of which nothing is public.
const _notPublic6 = [
  ([0x20, 0x01, 0x00], 23),
  ([0x20, 0x01, 0x0D, 0xB8], 32),
  // An IPv4 address in another form.
  ([0x20, 0x02], 16),
  ([0x3F, 0xFF, 0x00], 20),
];

bool _startsWith(Uint8List bytes, List<int> start, int bits) {
  for (var at = 0; at * 8 < bits; at++) {
    final left = bits - at * 8;
    final mask = left >= 8 ? 0xFF : 0xFF << (8 - left) & 0xFF;
    if (bytes[at] & mask != start[at] & mask) return false;
  }
  return true;
}
