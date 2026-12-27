import 'dart:async';

import 'package:flutter/foundation.dart';

import '../recording/recording_files.dart';
import '../soundboard/sound_files.dart';
import '../sounds/sound_player.dart';
import '../api/host_info.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_key_link.dart';
import '../hotkeys/hotkeys.dart';
import '../voice_input/voice_input.dart';
import 'call_volumes.dart';
import 'device_keys.dart';
import 'session.dart';
import 'session_store.dart';
import 'settings.dart';

const perhapsDeleted =
    'The server did not answer, so your account may already be deleted. Sign in '
    'again to find out.';

/// Whether someone is signed in, and to which server.
class AppModel extends ChangeNotifier {
  AppModel({
    required this.store,
    required this.voice,
    required this.makeApi,
    required this.connectLive,
    required this.settings,
    this.hotkeys,
    this.soundFiles = const SystemSoundFiles(),
    this.soundPlayer,
    this.recordingFiles = const SystemRecordingFiles(),
    this.playRecordingSound,
    DeviceKeyStore? deviceKey,
  }) : _deviceKeys = deviceKey == null ? null : DeviceKeys(deviceKey);

  final SessionStore store;

  /// Null keeps this device's key in memory only.
  final DeviceKeys? _deviceKeys;

  /// Where the key of whoever signed in is. The server can change its mind about who that
  /// is, but that does not change this.
  DeviceKeyStore? _deviceKey;

  /// Every call goes through this, so that the microphone starts closed.
  final VoiceInput voice;

  /// Null on a phone, which has no keys to press.
  final Hotkeys? hotkeys;

  /// The sounds that this person can play into a call.
  final SoundFiles soundFiles;

  /// Null where Null9 can't play sounds to the person alone.
  final SoundPlayer? soundPlayer;

  /// Where this person's recordings go.
  final RecordingFiles recordingFiles;

  /// Says by ear that a call is recorded, and completes when the sound has ended.
  final Future<void> Function()? playRecordingSound;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  /// What this device keeps, some of it about people.
  final Settings settings;

  bool isStarting = true;
  bool _isSigningOut = false;

  /// Whether the key store holds a session.
  bool _isSaved = false;
  Session? session;

  /// Something to tell the person, such as why they were signed out.
  String? notice;

  /// Opens the session from last time, if there is one.
  Future<void> start() async {
    try {
      final saved = await store.load();
      if (saved != null) {
        _isSaved = true;
        final api = makeApi(saved.address)..token = saved.token;
        _open(saved.address, api, saved.account);
      }
    } on SessionStoreException {
      // Signing in explains what is missing.
    }
    isStarting = false;
    notifyListeners();
  }

  /// What the server at [address] says about itself, before anyone joins it.
  Future<HostInfo> about(ServerAddress address) async {
    final api = makeApi(address);
    try {
      return await api.about();
    } finally {
      api.close();
    }
  }

  Future<void> signIn(
    ServerAddress address, {
    required String username,
    required String password,
  }) => _enter(
    address,
    (api) => api.signIn(username: username, password: password),
  );

  /// Makes the first account on the new server at [address].
  Future<void> setUp(
    ServerAddress address, {
    required String code,
    required String username,
    required String password,
    String? displayName,
  }) => _enter(
    address,
    (api) => api.setUp(
      code: code,
      username: username,
      password: password,
      displayName: displayName,
    ),
  );

  Future<void> register(
    Invitation invite, {
    required String username,
    required String password,
    String? displayName,
  }) => _enter(
    invite.address,
    (api) => api.register(
      invite: invite.code,
      username: username,
      password: password,
      displayName: displayName,
    ),
  );

  Future<void> _enter(
    ServerAddress address,
    Future<SignedIn> Function(Null9Api api) ask,
  ) async {
    final api = makeApi(address);
    final SignedIn(:account, :token) = await () async {
      try {
        return await ask(api);
      } on ApiException {
        api.close();
        rethrow;
      }
    }();
    api.token = token;
    notice = null;
    try {
      await store.save(SavedSession(address, token, account));
      _isSaved = true;
    } on SessionStoreException {
      notice =
          'This system has no working key store, so you will have to sign in '
          'again next time.';
    }
    _open(address, api, account);
    notifyListeners();
  }

  void _open(ServerAddress address, Null9Api api, Account account) {
    final token = api.token!;
    final opened = session = Session(
      address: address,
      api: api,
      account: account,
      connectLive: () => connectLive(address, token),
      voice: voice,
      onEnded: _onEnded,
      deviceKey: _deviceKey = _deviceKeys?.of(address, account.id),
    );
    opened.start();
  }

  void _onEnded(SessionEnd end) {
    // The server may say so before it answers, and the person asked for more than that.
    if (_isSigningOut) return;
    if (end case SessionEnd.deleted || SessionEnd.deletedElsewhere) {
      CallVolumes.forget(settings);
    }
    unawaited(
      _close(isByPerson: end == SessionEnd.deleted, switch (end) {
        SessionEnd.signedOut => 'You were signed out. Sign in to go on.',
        SessionEnd.deleted =>
          'Your account was deleted. Removing your messages and files can take '
              'a while if there are many.',
        SessionEnd.deletedElsewhere => 'This account was deleted.',
        SessionEnd.perhapsDeleted => perhapsDeleted,
      }),
    );
  }

  Future<void> signOut() async {
    final api = session?.api;
    // This device forgets the session whatever the answer is.
    api?.onSignedOut = null;
    _isSigningOut = true;
    var hasEnded = true;
    try {
      await api?.signOut();
    } on ApiException catch (error) {
      hasEnded = error.problem == ApiProblem.signedOut;
    } finally {
      _isSigningOut = false;
    }
    final isErased = await _close(null, isByPerson: true);
    if (!hasEnded && !isErased) {
      notice =
          'The server could not be reached, and the session could not be erased '
          "from this device's key store. Unlock the key store, then sign in and "
          'out again.';
      notifyListeners();
    }
  }

  /// Answers whether no session is left on this device. Only the person can end it for
  /// good, so only then does the device forget its key.
  Future<bool> _close(String? reason, {required bool isByPerson}) async {
    final closing = session;
    if (closing == null) return true;
    session = null;
    notice = reason;
    notifyListeners();
    closing.dispose();
    if (isByPerson && !await _eraseDeviceKey()) {
      notice = [
        ?reason,
        "This device's key could not be erased from the system's key store.",
      ].join(' ');
      notifyListeners();
    }
    try {
      await store.clear();
      _isSaved = false;
    } on SessionStoreException {
      // Nothing to erase if it was never saved.
    }
    return !_isSaved;
  }

  /// Answers whether this device has no key of that account any more.
  Future<bool> _eraseDeviceKey() async {
    try {
      await _deviceKey?.clear();
      return true;
    } on DeviceKeyStoreException {
      return false;
    }
  }

  void dismissNotice() {
    notice = null;
    notifyListeners();
  }

  @override
  void dispose() {
    session?.dispose();
    super.dispose();
  }
}
