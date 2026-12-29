import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// A certificate that is on a card. Null9 needs its public key, and the names in it only so
/// that the person can choose the right one.
class CardCertificate {
  /// Takes it in DER, as cards hold it. Throws a [FormatException] if it is something else.
  factory CardCertificate.read(Uint8List der) {
    try {
      final whole = _Part.read(der, 0);
      final parts = whole.children.first.children;
      // The version comes first, but the oldest kind leaves it out.
      final start = parts.first.tag == 0xa0 ? 1 : 0;
      return CardCertificate._(
        publicKey: parts[start + 5].bytes,
        holder: _commonName(parts[start + 4]),
        issuer: _commonName(parts[start + 2]),
      );
    } on RangeError {
      throw const FormatException('Not a certificate');
    } on StateError {
      throw const FormatException('Not a certificate');
    }
  }

  CardCertificate._({
    required this.publicKey,
    required this.holder,
    required this.issuer,
  });

  /// As a DER `SubjectPublicKeyInfo`.
  final Uint8List publicKey;

  /// Who it is for and who made it. Empty if it does not say.
  final String holder;
  final String issuer;

  /// Null for a kind that the server does not take.
  late final CardKeyKind? kind = CardKeyKind.of(publicKey);

  static String _commonName(_Part names) {
    const commonName = [0x55, 0x04, 0x03];
    for (final group in names.children) {
      for (final name in group.children) {
        final [kind, value, ...] = name.children;
        if (!_same(kind.content, commonName)) continue;
        final text = switch (value.tag) {
          0x1e => String.fromCharCodes([
            for (var i = 0; i + 1 < value.content.length; i += 2)
              value.content[i] << 8 | value.content[i + 1],
          ]),
          _ => utf8.decode(value.content, allowMalformed: true),
        };
        // It may hold anything, and is shown in one line.
        final line = text.replaceAll(RegExp(r'[\p{C}\s]+', unicode: true), ' ');
        return String.fromCharCodes(line.trim().runes.take(80));
      }
    }
    return '';
  }
}

/// The kinds of key that the server takes. Each has one kind of signature, and there is no
/// choice: see `docs/server-api.md`.
enum CardKeyKind {
  p256,
  p384,

  /// 2048 to 4096 bits. Signs with PSS and SHA-256.
  rsa;

  static CardKeyKind? of(Uint8List publicKey) {
    try {
      final [algorithm, key, ...] = _Part.read(publicKey, 0).children;
      final [kind, ...parameters] = algorithm.children;
      if (_same(kind.content, _ec)) {
        if (_same(parameters.first.content, _p256)) return p256;
        if (_same(parameters.first.content, _p384)) return p384;
      } else if (_same(kind.content, _rsa)) {
        // The first byte says how many bits are left over, which is none.
        final numbers = _Part.read(key.content, 1).children;
        final modulus = numbers.first.content;
        final start = modulus.first == 0 ? 1 : 0;
        final bits =
            (modulus.length - start - 1) * 8 + modulus[start].bitLength;
        if (bits >= 2048 && bits <= 4096) return rsa;
      }
      return null;
    } on RangeError {
      return null;
    } on StateError {
      return null;
    } on FormatException {
      return null;
    }
  }

  static const _ec = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01];
  static const _p256 = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07];
  static const _p384 = [0x2b, 0x81, 0x04, 0x00, 0x22];
  static const _rsa = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];

  /// Turns an ECDSA signature in DER into the one form that the server takes.
  Uint8List fixed(Uint8List der) {
    final length = this == p256 ? 32 : 48;
    final numbers = _Part.read(der, 0).children;
    final whole = Uint8List(2 * length);
    for (final (i, number) in numbers.take(2).indexed) {
      final bytes = number.content;
      final start = max(0, bytes.length - length);
      if (bytes.take(start).any((byte) => byte != 0)) {
        throw const FormatException('Not a signature');
      }
      final short = Uint8List.sublistView(bytes, start);
      whole.setAll((i + 1) * length - short.length, short);
    }
    return whole;
  }
}

bool _same(List<int> a, List<int> b) =>
    a.length == b.length && a.indexed.every((one) => b[one.$1] == one.$2);

/// One part of something in DER. Reading past the end throws a [RangeError].
class _Part {
  _Part(this.tag, this.bytes, this.content);

  factory _Part.read(Uint8List from, int at) {
    final tag = from[at];
    var start = at + 2;
    var length = from[at + 1];
    if (length > 0x82 || length == 0x80) {
      throw const FormatException('Too long');
    }
    if (length > 0x80) {
      final end = start + length - 0x80;
      length = 0;
      while (start < end) {
        length = length << 8 | from[start++];
      }
    }
    return _Part(
      tag,
      Uint8List.sublistView(from, at, start + length),
      Uint8List.sublistView(from, start, start + length),
    );
  }

  final int tag;

  /// With the tag and the length.
  final Uint8List bytes;
  final Uint8List content;

  List<_Part> get children {
    final all = <_Part>[];
    for (var at = 0; at < content.length; at += all.last.bytes.length) {
      all.add(_Part.read(content, at));
    }
    return all;
  }
}
