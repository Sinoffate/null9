import 'dart:convert';
import 'dart:math';

import '../call/call_key_link.dart';

/// What OBS must say to stream through this app, so that no other program or web page can.
/// See `docs/obs-streams.md`.
class StreamPassword {
  StreamPassword(this._store);

  final SecretStore _store;

  /// The one from before, so that OBS keeps working, or a new one. It is not kept where
  /// the system has no working key store.
  Future<({String text, bool isKept})> load() async {
    try {
      if (await _store.load() case final text?) {
        return (text: text, isKept: true);
      }
    } on SecretStoreException {
      // The old one may still be there, so nothing is written over it.
      return (text: _make(), isKept: false);
    }
    return renew();
  }

  /// Makes a new one. The one from before stops working.
  Future<({String text, bool isKept})> renew() async {
    final text = _make();
    try {
      await _store.save(text);
      return (text: text, isKept: true);
    } on SecretStoreException {
      return (text: text, isKept: false);
    }
  }

  static String _make() {
    final random = Random.secure();
    final bytes = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}
