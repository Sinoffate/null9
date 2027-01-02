import '../call/call_key_link.dart';
import 'session_store.dart';
import 'settings.dart';

/// Keeps one secret of this device in the system's key store.
///
/// The normal settings note that there is one, and nothing more about it. A key store that
/// lost it looks the same as one that never had it.
class SystemSecret implements SecretStore {
  SystemSecret(this._settings, this._entry, {required this._note});

  /// The device key of the sign-in on this device.
  SystemSecret.deviceKey(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('device_key'),
        note: 'device_key.saved',
      );

  /// Whom people verified on this device, and which devices they have seen.
  SystemSecret.knownDevices(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('known_devices'),
        note: 'known_devices.saved',
      );

  /// What opens the private messages that are stored on this device.
  SystemSecret.messageKeys(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('message_keys'),
        note: 'message_keys.saved',
      );

  /// What OBS must say to stream through this app.
  SystemSecret.streamPassword(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('stream_password'),
        note: 'stream_password.saved',
      );

  /// The key that someone made on Steam to read their list of games.
  SystemSecret.steamKey(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('steam_key'),
        note: 'steam_key.saved',
      );

  /// The sign-in to Plex.
  SystemSecret.plex(Settings settings)
    : this(settings, const SystemKeyEntry('plex'), note: 'plex.saved');

  /// The sign-ins to the Seerr of each server.
  SystemSecret.seerr(Settings settings)
    : this(settings, const SystemKeyEntry('seerr'), note: 'seerr.saved');

  /// The pass that this person is a guest with, until it ends.
  SystemSecret.guest(Settings settings)
    : this(settings, const SystemKeyEntry('guest'), note: 'guest.saved');

  /// Texts for a game shelf that are not saved yet.
  SystemSecret.sectionDrafts(Settings settings)
    : this(
        settings,
        const SystemKeyEntry('section_drafts'),
        note: 'section_drafts.saved',
      );

  final Settings _settings;
  final SystemKeyEntry _entry;
  final String _note;

  @override
  bool get wasSaved => _settings.choice<bool>(_note) ?? false;

  @override
  Future<String?> load() => _use(_entry.read);

  @override
  Future<void> save(String secret) async {
    await _use(() => _entry.write(secret));
    if (!wasSaved) _settings.setChoice(_note, true);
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
      throw const SecretStoreException();
    }
  }
}
