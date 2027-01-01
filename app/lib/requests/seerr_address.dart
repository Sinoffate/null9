final _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');
final _ascii = RegExp(r'^[\x21-\x7E]+$');
final _digits = RegExp(r'^[0-9]+$');

/// The one way to write the address of a Seerr, or null for anything else.
///
/// The rules are those of `server/src/seerr.rs`. The app checks them again, because someone who
/// changed the server could otherwise lead a person's sign-in elsewhere than what they read.
String? cleanSeerrAddress(String typed) {
  final plain = typed.trim();
  // Small letters could turn other signs into plain ones, such as the one for Kelvin.
  if (!_ascii.hasMatch(plain)) return null;
  var rest = plain.toLowerCase();
  if (!rest.startsWith('https://')) return null;
  rest = rest.substring('https://'.length);
  if (rest.endsWith('/')) rest = rest.substring(0, rest.length - 1);
  final colon = rest.indexOf(':');
  final host = colon < 0 ? rest : rest.substring(0, colon);
  if (host.length > 253 || !host.split('.').every(_label.hasMatch)) return null;
  if (colon < 0) return 'https://$host';
  final digits = rest.substring(colon + 1);
  final port = _digits.hasMatch(digits) ? int.tryParse(digits) : null;
  if (port == null || port == 0 || port > 65535) return null;
  return port == 443 ? 'https://$host' : 'https://$host:$port';
}

/// What a server said, if it is an address in that one way.
String? seerrAddressIn(Object? said) =>
    said is String && cleanSeerrAddress(said) == said ? said : null;
