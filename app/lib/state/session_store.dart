import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/models.dart';
import '../api/server_address.dart';

/// What the app needs to start again without asking for the password.
class SavedSession {
  const SavedSession(this.address, this.token, this.account);

  final ServerAddress address;
  final String token;
  final Account account;

  String encode() => jsonEncode({
    'address': '$address',
    'token': token,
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

/// Keeps the session in the system's own key store.
class SystemSessionStore implements SessionStore {
  static const _storage = FlutterSecureStorage();
  static const _key = 'session';

  Future<T> _use<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PlatformException {
      throw const SessionStoreException();
    } on MissingPluginException {
      throw const SessionStoreException();
    }
  }

  @override
  Future<SavedSession?> load() => _use(() async {
    final text = await _storage.read(key: _key);
    return text == null ? null : SavedSession.decode(text);
  });

  @override
  Future<void> save(SavedSession session) =>
      _use(() => _storage.write(key: _key, value: session.encode()));

  @override
  Future<void> clear() => _use(() => _storage.delete(key: _key));
}
