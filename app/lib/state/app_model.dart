import 'dart:async';

import 'package:flutter/foundation.dart';

import '../activity/game_sharing.dart';
import '../game_settings/game_switcher.dart';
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
import '../direct/direct_messages.dart';
import '../guests/guest_visit.dart';
import '../guests/models.dart';
import '../hotkeys/hotkeys.dart';
import '../plex/plex_account.dart';
import '../requests/seerr_accounts.dart';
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
    this.plex,
    this.gameSwitcher,
    this.seerr,
    this.makeDirect,
    SecretStore? deviceKey,
    KnownDevices? knownDevices,
    this.connectGuest = _noGuests,
    this.guestStore,
    this.now = DateTime.now,
  }) : _deviceKeys = deviceKey == null ? null : DeviceKeys(deviceKey),
       knownDevices = knownDevices ?? KnownDevices(null) {
    this.knownDevices.onLeftBehindDeleted = (server, accountId) =>
        _erase(_deviceKeys?.of(ServerAddress.parse(server), accountId));
  }

  final SessionStore store;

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

  /// The sign-in to Plex of whoever is signed in here.
  final PlexAccount? plex;

  /// Null on a phone too.
  final GameSwitcher? gameSwitcher;

  /// Their sign-ins to the Seerr of each server.
  final SeerrAccounts? seerr;

  /// Null in an app without private conversations.
  final DirectMessages Function(Session session)? makeDirect;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  /// The same for the live connection of a guest.
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectGuest;

  static Future<LiveSocket> _noGuests(ServerAddress address, String token) =>
      Future.error(ApiException.offline);

  /// Keeps the pass that this person is a guest with. Null keeps it in memory only.
  final SecretStore? guestStore;
  final DateTime Function() now;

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
    await _findVisit();
  }

  /// The pass that this person is a guest with, or was until a moment ago.
  GuestVisit? visit;

  /// A pass that they look at, and have not used yet.
  GuestVisit? newVisit;

  /// Whether the page for guests takes the place of everything else. It can be put away for
  /// the servers of this person, while the call goes on.
  bool get isVisitOpen => _isVisitOpen && shownVisit != null;
  bool _isVisitOpen = false;

  void showVisit({bool isOpen = true}) {
    _isVisitOpen = isOpen;
    notifyListeners();
  }

  /// What the page for guests shows. Null if there is nothing.
  GuestVisit? get shownVisit => newVisit ?? visit;

  late final _visitTools = VisitTools(
    makeApi: makeApi,
    connect: connectGuest,
    voice: voice,
    store: guestStore,
    makeRoom: _makeRoom,
    now: now,
  );

  /// Shows the pass that [link] is for. The person says whether to contact the server.
  void openGuestLink(GuestLink link) {
    for (final open in [?newVisit, ?visit]) {
      if (open.link == link && !open.isOver) return showVisit();
    }
    _isVisitOpen = true;
    newVisit?.dispose();
    newVisit = GuestVisit(link, _visitTools)..addListener(_onVisit);
    notifyListeners();
  }

  /// Leaves the call of this device, and what it streams, for that of [newVisit].
  Future<void> _makeRoom() async {
    if (newVisit case final next? when next.stay != null) {
      final old = visit;
      visit = next;
      newVisit = null;
      if (old != null) {
        _putAway(old);
        await old.callEnded;
      }
    }
    if (voice.calls.streaming.state.value.isOn) {
      await voice.calls.streaming.stop();
    }
    await session?.leaveCall();
  }

  Future<void> _findVisit() async {
    final found = await GuestVisit.lastOne(_visitTools);
    if (found == null || visit != null) return;
    visit = found..addListener(_onVisit);
    // It is the first thing to ask someone without a session. Others see it below theirs.
    _isVisitOpen = !_isSaved && session == null;
    notifyListeners();
  }

  bool _wasElsewhere = false;
  bool _isDisposed = false;

  /// Those that were put away while their call still ends.
  final _ending = <GuestVisit>{};

  bool get _isGuestInCall =>
      (visit?.holdsCall ?? false) || _ending.any((one) => one.holdsCall);

  /// Waits for a call that is ending. One that goes on is not waited for.
  Future<void> _untilGuestLeft() => Future.wait([
    ?visit?.callEnded,
    for (final one in _ending) ?one.callEnded,
  ]);

  void _putAway(GuestVisit closing) {
    closing.dispose();
    if (!closing.holdsCall) return;
    _ending.add(closing);
    unawaited(
      closing.callEnded!.then((_) {
        _ending.remove(closing);
        if (!_isDisposed) _onVisit();
      }),
    );
  }

  void _onVisit() {
    final isElsewhere = _isGuestInCall;
    // The call of a guest took it.
    if (_wasElsewhere && !isElsewhere) session?.takeWatching();
    _wasElsewhere = isElsewhere;
    notifyListeners();
  }

  /// Puts away what [shownVisit] shows. Whoever is still a guest leaves.
  void closeVisit() {
    final closing = shownVisit;
    if (closing == null) return;
    closing == newVisit ? newVisit = null : visit = null;
    _putAway(closing);
    if (session != null) _isVisitOpen = false;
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
      isCallElsewhere: () => _isGuestInCall,
      untilCallIsFree: _untilGuestLeft,
      games: games,
      makeDirect: makeDirect,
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
    unawaited(plex?.open('$address ${account.id}'));
    gameSwitcher?.open();
    if (seerr case final seerr?) {
      unawaited(seerr.open('$address ${account.id}'));
      opened.addListener(() {
        if (opened.server case final server?) {
          seerr.see(server.id, server.seerrAddress);
        }
      });
    }
  }

  void _onEnded(SessionEnd end) {
    // The server may say so before it answers, and the person asked for more than that.
    if (_isSigningOut) return;
    if (end case SessionEnd.deleted || SessionEnd.deletedElsewhere) {
      CallVolumes.forget(settings);
      gameSwitcher?.forgetPeople();
      if (session case final session?) {
        settings.saveWhispers(session.account.id, const []);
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
    final directEnd = closing.closeDirect(erases: isByPerson);
    closing.dispose();
    gameSwitcher?.close();
    // Another account can't see what stays, but their own can once they are back.
    if (!isByPerson) {
      plex?.close();
      seerr?.close();
    }
    await directEnd;
    final left = [
      if (isByPerson && !(await seerr?.signOut() ?? true)) "Your sign-in to Seerr could not be erased from the system's key store.",
      if (isByPerson && !(await plex?.signOut() ?? true))
        "Your sign-in to Plex could not be erased from the system's key store.",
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
    _isDisposed = true;
    newVisit?.dispose();
    visit?.dispose();
    session?.dispose();
    gameSwitcher?.dispose();
    streamerMode.dispose();
    super.dispose();
  }
}
