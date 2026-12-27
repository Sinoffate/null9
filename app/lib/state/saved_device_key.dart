import '../call/call_key_link.dart';
import 'device_keys.dart';
import 'session_store.dart';
import 'settings.dart';

/// Keeps the device keys of this device, as [DeviceKeys] writes them.
///
/// The normal settings note that there is one, and nothing more about it. A key store that
/// lost the key looks the same as one that never had it.
class SavedDeviceKey implements DeviceKeyStore {
  SavedDeviceKey(
    this._settings, {
    this._entry = const SystemKeyEntry('device_key'),
  });

  static const _note = 'device_key.saved';

  final Settings _settings;
  final SystemKeyEntry _entry;

  @override
  bool get wasSaved => _settings.choice<bool>(_note) ?? false;

  @override
  Future<String?> load() => _use(_entry.read);

  @override
  Future<void> save(String key) async {
    await _use(() => _entry.write(key));
    _settings.setChoice(_note, true);
  }

  @override
  Future<void> clear() async {
    await _use(_entry.delete);
    if (wasSaved) _settings.setChoice(_note, null);
  }

  static Future<T> _use<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on SessionStoreException {
      throw const DeviceKeyStoreException();
    }
  }
}
