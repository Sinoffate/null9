import 'dart:convert';

import '../api/server_address.dart';
import '../call/call_key_link.dart';

typedef _Owner = ({String server, String account});

/// The device key of each account that was signed in on this device.
///
/// Only what the person does here deletes one. A server could otherwise make everyone who
/// verified this device do it again, until they no longer look closely.
class DeviceKeys {
  DeviceKeys(this._store);

  final DeviceKeyStore _store;

  /// Runs one use of the store after another, because each account's key is in one entry.
  Future<void> _last = Future.value();

  /// Whether the store had nothing usable when it was last read, although it should have.
  bool _isLost = false;

  /// The place for the key of one account. No other account ever gets that key, so that
  /// nobody can link them.
  DeviceKeyStore of(ServerAddress server, String accountId) =>
      _KeyOfAccount(this, (server: '$server', account: accountId));

  Future<T> _inTurn<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Map<_Owner, String>> _read() async {
    final saved = await _store.load();
    final keys = saved == null ? null : _decode(saved);
    _isLost = keys == null && (saved != null || _store.wasSaved);
    return keys ?? {};
  }

  Future<void> _write(Map<_Owner, String> keys) async {
    await (keys.isEmpty ? _store.clear() : _store.save(_encode(keys)));
    _isLost = false;
  }

  static String _encode(Map<_Owner, String> keys) => jsonEncode({
    'keys': [
      for (final MapEntry(key: owner, value: key) in keys.entries)
        {'server': owner.server, 'account': owner.account, 'key': key},
    ],
  });

  /// Null if any of it is damaged.
  static Map<_Owner, String>? _decode(String saved) {
    try {
      final json = jsonDecode(saved) as Map<String, Object?>;
      return {
        for (final one in (json['keys'] as List).cast<Map<String, Object?>>())
          (server: one['server'] as String, account: one['account'] as String):
              one['key'] as String,
      };
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

class _KeyOfAccount implements DeviceKeyStore {
  const _KeyOfAccount(this._keys, this._owner);

  final DeviceKeys _keys;
  final _Owner _owner;

  /// The store does not tell whose keys it lost, so this may have been one of them.
  @override
  bool get wasSaved => _keys._isLost;

  @override
  Future<String?> load() =>
      _keys._inTurn(() async => (await _keys._read())[_owner]);

  @override
  Future<void> save(String key) => _keys._inTurn(
    () async => _keys._write({...await _keys._read(), _owner: key}),
  );

  @override
  Future<void> clear() => _keys._inTurn(() async {
    try {
      final keys = await _keys._read();
      if (keys.remove(_owner) != null || keys.isEmpty) await _keys._write(keys);
    } on DeviceKeyStoreException {
      // Nothing to erase if nothing was ever saved.
      if (_keys._store.wasSaved) rethrow;
    }
  });
}
