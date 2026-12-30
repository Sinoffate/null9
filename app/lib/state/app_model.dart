import 'dart:async';

import 'package:flutter/foundation.dart';

import '../activity/game_sharing.dart';
import '../recording/recording_files.dart';
import '../soundboard/sound_files.dart';
import '../sounds/sound_player.dart';
import '../streamer_mode/streamer_mode.dart';
import '../api/host_info.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_key_link.dart';
import '../games_in_common/my_games.dart';
import '../games_in_common/steam.dart';
import '../games_in_common/steam_link.dart';
import '../hotkeys/hotkeys.dart';
import '../two_factor/models.dart';
import '../voice_input/voice_input.dart';
import '../voice_messages/voice_output.dart';
import '../whispers/saved_whisper.dart';
import 'call_volumes.dart';
import 'device_keys.dart';
import 'known_devices.dart';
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
    this.voiceOutput,
    this.recordingFiles = const SystemRecordingFiles(),
    this.playRecordingSound,
    this.idleTime,
    this.askStillThere,
    this.games,
    this._steamKey,
    SteamApi? steam,
    SecretStore? deviceKey,
    KnownDevices? knownDevices,
  }) : _steam = steam ?? HttpSteam(),
       _deviceKeys = deviceKey == null ? null : DeviceKeys(deviceKey),
       knownDevices = knownDevices ?? KnownDevices(null) {
    this.knownDevices.onLeftBehindDeleted = (server, accountId) =>
        _erase(_deviceKeys?.of(ServerAddress.parse(server), accountId));
  }

  final SessionStore store;

  /// Null keeps no key for Steam.
  final SecretStore? _steamKey;
  final SteamApi _steam;

  /// Null keeps this device's key in memory only.
  final DeviceKeys? _deviceKeys;

  /// Where the key of whoever signed in is. The server can change its mind about who that
  /// is, but that does not change this.
  SecretStore? _deviceKey;

  /// Whom each account verified on this device.
  final KnownDevices knownDevices;

  /// Every call goes through this, so that the microphone starts closed.
  final VoiceInput voice;

  /// Null on a phone, which has no keys to press.
  final Hotkeys? hotkeys;

  /// The sounds that this person can play into a call.
  final SoundFiles soundFiles;

  /// Null where Null9 can't play sounds to the person alone.
  final SoundPlayer? soundPlayer;

  /// What plays voice messages. Null for this system's own.
  final VoiceOutput? voiceOutput;

  /// Where this person's recordings go.
  final RecordingFiles recordingFiles;

  /// Says by ear that a call is recorded, and completes when the sound has ended.
  final Future<bool> Function()? playRecordingSound;

  /// How long nobody has used this computer. Null on a system that never says so, where
  /// nobody is moved for being away.
  final Future<Duration?> Function()? idleTime;

  /// Plays the sound that goes with the question.
  final void Function()? askStillThere;

  /// Null on a phone, which can't tell which game runs.
  final GameSharing? games;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  /// What this device keeps, some of it about people.
  final Settings settings;

  /// What stays off the screen while this person streams.
  late final streamerMode = StreamerMode(
    settings,
    voice.calls,
    addressOf: () => session?.address.toString(),
  );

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
    Proof? proof,
  }) => _enter(
    address,
    (api) => api.signIn(username: username, password: password, proof: proof),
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
    _open(address, api, account, isNewSignIn: true);
    notifyListeners();
  }

  void _open(
    ServerAddress address,
    Null9Api api,
    Account account, {
    bool isNewSignIn = false,
  }) {
    final token = api.token!;
    final opened = session = Session(
      address: address,
      api: api,
      account: account,
      connectLive: () => connectLive(address, token),
      voice: voice,
      onEnded: _onEnded,
      deviceKey: _deviceKey = _deviceKeys?.of(address, account.id),
      knownDevices: knownDevices,
      asksAboutLists: isNewSignIn,
      sharesTyping: () => settings.sharesTyping,
      triesNext: () => settings.triesNext,
      triesLater: () => settings.triesLater,
      games: games,
      steam: SteamLink(
        api: _steam,
        settings: settings,
        keys: _steamKey,
        server: '$address',
        accountId: account.id,
      ),
      idleness: switch (idleTime) {
        final read? => (
          changes: settings,
          isShared: () => settings.triesNext && settings.sharesIdle,
          read: read,
        ),
        null => null,
      },
    );
    opened.start();
  }

  void _onEnded(SessionEnd end) {
    // The server may say so before it answers, and the person asked for more than that.
    if (_isSigningOut) return;
    if (end case SessionEnd.deleted || SessionEnd.deletedElsewhere) {
      CallVolumes.forget(settings);
      if (session case final session?) {
        settings.saveWhispers(session.account.id, const []);
        MyGames.forget(settings, session.account.id);
        SteamLink.forget(settings, session.account.id);
      }
    }
    unawaited(
      _close(isByPerson: end == SessionEnd.deleted, switch (end) {
        SessionEnd.signedOut => 'You were signed out. Sign in to go on.',
        SessionEnd.deleted =>
          'Your account was deleted. Removing your messages and files can take '
              'a while if there are many.',
        SessionEnd.deletedElsewhere when knownDevices.verified.isNotEmpty =>
          'The server says that this account was deleted. Null9 cannot check '
              'that, so it keeps the list of people you verified on this device.',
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

  /// Answers whether no session is left on this device. Only what the person does here
  /// [isByPerson]. A server could otherwise make the app forget its key and whom they
  /// verified.
  Future<bool> _close(String? reason, {required bool isByPerson}) async {
    final closing = session;
    if (closing == null) return true;
    session = null;
    notice = reason;
    notifyListeners();
    closing.dispose();
    closing.steam?.cancel();
    // Nobody has to connect Steam to sign out, so that asks nothing of the key store.
    final steamKey = _steamKey?.wasSaved ?? false ? _steamKey : null;
    if (isByPerson) SteamLink.forget(settings, closing.account.id);
    final left = [
      if (isByPerson && !await _erase(steamKey))
        "Your Steam key could not be erased from the system's key store. Cancel it "
            "on Steam's page for keys.",
      if (isByPerson && !await _erase(_deviceKey))
        "This device's key could not be erased from the system's key store.",
      if (isByPerson && !await knownDevices.delete())
        "The list of people you verified could not be erased from the system's key "
            'store.',
    ];
    if (left.isNotEmpty) {
      notice = [?reason, ...left].join(' ');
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

  /// Answers whether nothing is left there.
  static Future<bool> _erase(SecretStore? deviceKey) async {
    try {
      await deviceKey?.clear();
      return true;
    } on SecretStoreException {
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
    streamerMode.dispose();
    super.dispose();
  }
}
