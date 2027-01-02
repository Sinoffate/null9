import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/models.dart';
import '../api/server_address.dart';

/// What the app needs to start again without asking for the password.
class SavedSession {
  const SavedSession(
    this.address,
    this.token,
    this.account, {
    this.isTied = false,
  });

  final ServerAddress address;
  final String token;
  final Account account;

  /// Whether the person signed in at the login service of the server.
  final bool isTied;

  String encode() => jsonEncode({
    'address': '$address',
    'token': token,
    'is_tied': isTied,
    'account': {
      'id': account.id,
      'username': account.username,
      'display_name': account.displayName,
      'is_admin': account.isAdmin,
    },
  });

  /// Null if [text] was not written by [encode].
  static SavedSession? decode(String text) {
    try {
      final json = jsonDecode(text) as Json;
      return SavedSession(
        ServerAddress.parse(json['address'] as String),
        json['token'] as String,
        Account.fromJson(json['account'] as Json),
        isTied: json['is_tied'] == true,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  // The token is left out so that it cannot end up in a log.
  @override
  String toString() => 'SavedSession($address)';
}

/// The system's key store could not be used.
class SessionStoreException implements Exception {
  const SessionStoreException();
}

abstract interface class SessionStore {
  Future<SavedSession?> load();
  Future<void> save(SavedSession session);
  Future<void> clear();
}

/// One entry in the system's own key store.
///
/// Entries do not stand alone. On Windows and Linux all of them are kept as one, and a
/// store that can't be read may come back empty.
class SystemKeyEntry {
  const SystemKeyEntry(this._name);

  final String _name;

  // The plugin would otherwise erase what it can't read, and say nothing.
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );

  static Future<T> _use<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on Exception {
      // Each system's plugin has exceptions of its own.
      throw const SessionStoreException();
    }
  }

  Future<String?> read() => _use(() => _storage.read(key: _name));

  Future<void> write(String value) =>
      _use(() => _storage.write(key: _name, value: value));

  Future<void> delete() => _use(() => _storage.delete(key: _name));

  /// The same, but empties a store that can neither be read nor written, because nothing
  /// in it is of use any more.
  Future<void> writeAnew(String value) async {
    try {
      await write(value);
    } on SessionStoreException {
      if (await _isReadable()) rethrow;
      await _use(_storage.deleteAll);
      await write(value);
    }
  }

  static Future<bool> _isReadable() async {
    try {
      await _use(_storage.readAll);
      return true;
    } on SessionStoreException {
      return false;
    }
  }
}

/// Keeps the session in the system's own key store.
class SystemSessionStore implements SessionStore {
  static const _entry = SystemKeyEntry('session');

  @override
  Future<SavedSession?> load() async {
    final text = await _entry.read();
    return text == null ? null : SavedSession.decode(text);
  }

  // Someone just signed in again, so a store that is beyond repair starts empty.
  @override
  Future<void> save(SavedSession session) => _entry.writeAnew(session.encode());

  @override
  Future<void> clear() => _entry.delete();
}
