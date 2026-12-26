final _asciiHost = RegExp(r'^[a-z0-9._-]*[a-z0-9][a-z0-9._-]*$');
final _ipv6Host = RegExp(r'^[0-9a-f:.]+$');

/// Reads an address from a message. Returns null unless it is a plain web address
/// whose destination the app can show honestly.
///
/// Open the returned [Uri], never the typed text: browsers and Dart disagree about
/// some odd addresses.
Uri? parseWebLink(String address) {
  // Browsers read a backslash as a slash, so `https://a.example\@b.example` could
  // go to either.
  if (address.contains(r'\')) return null;

  final uri = Uri.tryParse(address);
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  // `https://bank.example@evil.example` goes to evil.example.
  if (uri.authority.contains('@')) return null;

  // Letters from other alphabets can copy a known name. Such names still work when
  // written in their `xn--` form, which can't be mistaken for another.
  final host = uri.host;
  final ipv6 = host.contains(':') && _ipv6Host.hasMatch(host);
  return ipv6 || _asciiHost.hasMatch(host) ? uri : null;
}
