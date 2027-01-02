import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech/speech.dart';

import '../ai/ai_notices.dart';
import '../debug_log/debug_log.dart';
import '../activity/game_sharing.dart';
import '../channel_copy/copy_places.dart';
import '../control/programs.dart';
import '../forms/form_draft.dart';
import '../game_settings/game_switcher.dart';
import '../quick_switcher/visited.dart';
import '../recording/recording_files.dart';
import '../soundboard/sound_files.dart';
import '../screenshots/screen_camera.dart';
import '../sounds/sound_player.dart';
import '../sounds/tones.dart';
import '../stream_log/stream_log.dart';
import '../streamer_mode/streamer_mode.dart';
import '../api/host_info.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_key_link.dart';
import '../call/network_changes.dart';
import '../counters/kept_counters.dart';
import '../games_in_common/my_games.dart';
import '../games_in_common/steam.dart';
import '../games_in_common/steam_link.dart';
import '../direct/direct_messages.dart';
import '../guests/guest_visit.dart';
import '../guests/models.dart';
import '../headset/headset_buttons.dart';
import '../phone_call/making_way.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkeys.dart';
import '../own_login/browser_trip.dart';
import '../own_login/models.dart';
import '../plex/plex_account.dart';
import '../requests/seerr_accounts.dart';
import '../run_timer/open_run.dart';
import '../start/start_choice.dart';
import '../start/starter.dart';
import '../terminal/terminal_socket.dart';
import '../two_factor/models.dart';
import '../voice_input/voice_input.dart';
import '../voice_messages/voice_output.dart';
import '../whispers/saved_whisper.dart';
import '../places/people_places.dart';
import 'call_volumes.dart';
import 'device_keys.dart';
import 'known_devices.dart';
import 'session.dart';
import 'session_store.dart';
import 'settings.dart';
import 'settings_sync.dart';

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
    this.connectBoard,
    required this.settings,
    this.hotkeys,
    this.headset,
    this.makingWay,
    this.soundFiles = const SystemSoundFiles(),
    this.soundPlayer,
    this.speechMaker,
    this.voiceOutput,
    this.recordingFiles = const SystemRecordingFiles(),
    CopyPlaces? copyPlaces,
    this.playRecordingSound,
    this.idleTime,
    this.networks,
    this.askStillThere,
    this.counted,
    this.now = DateTime.now,
    this.sayHandUp,
    this.playRoundSound,
    this.playTimerSound,
    this.sayKnock,
    this.games,
    this.screenCamera,
    this._steamKey,
    SteamApi? steam,
    this.plex,
    this.gameSwitcher,
    this.programs,
    this.seerr,
    this.makeDirect,
    this.findPreview,
    this.eraseDirect,
    this.loginBrowser,
    SecretStore? deviceKey,
    KnownDevices? knownDevices,
    this.connectGuest = _noGuests,
    this.guestStore,
    this.sectionDrafts,
    DebugLog? log,
  }) : copyPlaces = copyPlaces ?? CopyPlaces.forThisSystem(),
       _log = log ?? debugLog,
       _steam = steam ?? HttpSteam(),
       _deviceKeys = deviceKey == null ? null : DeviceKeys(deviceKey),
       knownDevices = knownDevices ?? KnownDevices(null) {
    this.knownDevices.onLeftBehindDeleted = (server, accountId) =>
        _eraseLeftBehind(ServerAddress.parse(server), accountId);
  }

  final SessionStore store;
  final DebugLog _log;

  /// Null keeps no key for Steam.
  final SecretStore? _steamKey;
  final SteamApi _steam;

  /// Looks at the page behind a link that the person sent. Null makes no previews.
  final FindPreview? findPreview;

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

  /// Null where Null9 can't ask for the buttons of headsets.
  final HeadsetButtons? headset;

  /// Null on a computer.
  final MakingWay? makingWay;

  /// The sounds that this person can play into a call.
  final SoundFiles soundFiles;

  /// Null where Null9 can't play sounds to the person alone.
  final SoundPlayer? soundPlayer;

  /// Turns typed lines into speech for a call. Null where Null9 can't.
  final SpeechMaker? speechMaker;

  /// What plays voice messages. Null for this system's own.
  final VoiceOutput? voiceOutput;

  /// Where this person's recordings go.
  final RecordingFiles recordingFiles;

  /// Where copies of channels go. Null where they can't be saved yet.
  final CopyPlaces? copyPlaces;

  /// Says by ear that a call is recorded, and completes when the sound has ended.
  final Future<bool> Function()? playRecordingSound;

  /// How long nobody has used this computer. Null on a system that never says so, where
  /// nobody is moved for being away.
  final Future<Duration?> Function()? idleTime;

  /// Says when this device went to another network. Null where nothing looks.
  final NetworkChanges? networks;

  /// Plays the sound that goes with the question.
  final void Function()? askStillThere;

  /// Says by ear whether a hotkey changed a counter.
  final void Function({required bool worked})? counted;

  /// The time of the day, for the sleep timer and for guest passes.
  final DateTime Function() now;

  /// Plays the sound for someone else who raised a hand in the call.
  final void Function()? sayHandUp;

  /// Plays a sound of something that the people in the call do together.
  final void Function(Tone tone)? playRoundSound;

  /// Plays a sound of a timer to this person alone.
  final void Function(Tone tone)? playTimerSound;

  /// Plays the sound for someone who knocks on the call.
  final void Function()? sayKnock;

  /// Null on a phone, which can't tell which game runs.
  final GameSharing? games;

  /// Null on a phone, which has a key of its own for screenshots.
  final ScreenCamera? screenCamera;

  /// The sign-in to Plex of whoever is signed in here.
  final PlexAccount? plex;

  /// Null on a phone too.
  final GameSwitcher? gameSwitcher;

  /// The programs that may control Null9. Null on a phone.
  final Programs? programs;

  /// Their sign-ins to the Seerr of each server.
  final SeerrAccounts? seerr;

  /// Null in an app without private conversations.
  final DirectMessages? Function(Session session)? makeDirect;

  /// Deletes the private messages that an account has on this device, also while the person
  /// does not see what is coming. Nobody may have them open. Answers whether nothing is left.
  final Future<bool> Function(ServerAddress server, String accountId)?
  eraseDirect;

  /// The way to the login services of servers. Null in an app without one.
  final LoginBrowser? loginBrowser;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  /// The same for one whiteboard.
  final Future<LiveSocket> Function(
    ServerAddress address,
    String token,
    String boardId,
  )?
  connectBoard;

  /// The same for the live connection of a guest.
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectGuest;

  static Future<LiveSocket> _noGuests(ServerAddress address, String token) =>
      Future.error(ApiException.offline);

  /// Keeps the pass that this person is a guest with. Null keeps it in memory only.
  final SecretStore? guestStore;

  /// Keeps what someone began to write for a game shelf. Null keeps it in memory only.
  final SecretStore? sectionDrafts;

  /// What this device keeps, some of it about people.
  final Settings settings;

  /// What stays off the screen while this person streams.
  late final streamerMode = StreamerMode(
    settings,
    voice.calls,
    addressOf: () => session?.address.toString(),
  );

  /// The person's own run timer.
  late final openRun = OpenRun(settings, presses: hotkeys?.presses);

  /// How this device's last streams went.
  late final streamLog = StreamLog(
    settings,
    voice.calls,
    now: now,
    streamerMode: streamerMode,
  );

  /// Goes where the person wants to be when they start Null9.
  late final starter = Starter(settings, now: now);

  bool isStarting = true;
  bool _isSigningOut = false;

  /// Whether the key store holds a session.
  bool _isSaved = false;
  Session? session;
  SettingsSync? _settingsSync;

  /// The counters with a hotkey or a file on this device. Null while nobody is signed in.
  KeptCounters? keptCounters;

  /// Something to tell the person, such as why they were signed out.
  String? notice;

  /// Opens the session from last time, if there is one.
  Future<void> start() async {
    try {
      final saved = await store.load();
      if (saved != null) {
        _isSaved = true;
        final api = makeApi(saved.address)..token = saved.token;
        settings.metPerson(isNew: false);
        _open(saved.address, api, saved.account, isTied: saved.isTied);
      }
    } on SessionStoreException {
      // Signing in explains what is missing.
    }
    isStarting = false;
    starter.use(session);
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
    connectTerminal: (address, token, groupId) =>
        connectTerminal(address, token, groupId, isGuest: true),
    voice: voice,
    store: guestStore,
    makeRoom: _makeRoom,
    networks: networks,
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

  /// So that no key goes on for a counter that is gone.
  void _dropCounterKeys(String counterId) {
    final hotkeys = this.hotkeys;
    if (hotkeys == null) return;
    var choices = hotkeys.choices;
    for (final step in const [CounterStep.more, CounterStep.less]) {
      choices = choices.having(CounterHotkey(counterId, step), null);
    }
    if (choices != hotkeys.choices) unawaited(hotkeys.change(choices));
  }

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
    if (_wasElsewhere && !isElsewhere) session?.takeCalls();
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
    isNew: false,
  );

  /// Whether the app offers to sign in at the login service of a server.
  bool get offersLogins => loginBrowser != null && settings.triesLater;

  /// The server whose login service ended the last session here, or null.
  ({ServerAddress address, bool needsCode})? loginToOffer;

  /// Sends the person to the login service of the server at [address].
  Future<BrowserTrip> startLogin(
    ServerAddress address,
    LoginService service, {
    Newcomer? newcomer,
  }) => BrowserTrip.start(
    browser: loginBrowser!,
    server: address,
    service: service,
    begin: (secretHash, back) async {
      final api = makeApi(address);
      try {
        return await api.startLogin(secretHash, back, newcomer: newcomer);
      } finally {
        api.close();
      }
    },
  );

  /// Signs in with what the browser brought back. A [newcomer] gets an account.
  Future<void> signInWithLogin(
    ServerAddress address,
    FinishedLogin login, {
    Newcomer? newcomer,
    String? code,
    Proof? proof,
  }) => _enter(
    address,
    (api) => api.signInWithLogin(
      login,
      newcomer: newcomer,
      code: code,
      proof: proof,
    ),
    isNew: newcomer != null,
    isTied: true,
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
    isNew: true,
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
    isNew: true,
  );

  Future<void> _enter(
    ServerAddress address,
    Future<SignedIn> Function(Null9Api api) ask, {
    required bool isNew,
    bool isTied = false,
  }) async {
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
    settings.metPerson(isNew: isNew);
    notice = null;
    loginToOffer = null;
    await _save(SavedSession(address, token, account, isTied: isTied));
    _open(address, api, account, isNewSignIn: true, isTied: isTied);
    starter.use(session);
    notifyListeners();
  }

  Future<void> _save(SavedSession saved) async {
    try {
      await store.save(saved);
      _isSaved = true;
    } on SessionStoreException {
      notice =
          'This system has no working key store, so you will have to sign in '
          'again next time.';
    }
  }

  void _open(
    ServerAddress address,
    Null9Api api,
    Account account, {
    bool isNewSignIn = false,
    bool isTied = false,
  }) {
    final opened = session = Session(
      address: address,
      api: api,
      account: account,
      connectLive: () => connectLive(address, api.token!),
      connectBoard: switch (connectBoard) {
        final connect? => (boardId) => connect(address, api.token!, boardId),
        null => null,
      },
      connectTerminal: (groupId) =>
          connectTerminal(address, api.token!, groupId),
      voice: voice,
      onEnded: _onEnded,
      deviceKey: _deviceKey = _deviceKeys?.of(address, account.id),
      knownDevices: knownDevices,
      asksAboutLists: isNewSignIn,
      isTied: isTied,
      loginBrowser: loginBrowser,
      // Only accounts that are tied get a new one.
      onNewToken: (token) async {
        final session = this.session;
        if (session?.api != api) return;
        await _save(
          SavedSession(address, token, session!.account, isTied: true),
        );
        notifyListeners();
      },
      sharesTyping: () => settings.sharesTyping,
      triesNext: () => settings.triesNext,
      triesLater: () => settings.triesLater,
      isCallElsewhere: () => _isGuestInCall,
      untilCallIsFree: _untilGuestLeft,
      wantsLinkPreviews: () => settings.showsLinkPreviews,
      findPreview: findPreview,
      settings: settings,
      aiNotices: AiNotices(account.id, settings),
      games: games,
      networks: networks,
      steam: SteamLink(
        api: _steam,
        settings: settings,
        keys: _steamKey,
        server: '$address',
        accountId: account.id,
      ),
      sectionDrafts: sectionDrafts,
      makeDirect: makeDirect,
      streamLog: streamLog,
      idleness: switch (idleTime) {
        final read? => (
          changes: settings,
          isShared: () => settings.triesNext && settings.sharesIdle,
          read: read,
        ),
        null => null,
      },
    );
    // First, because the session can end while it starts.
    keptCounters = KeptCounters(
      settings,
      accountId: account.id,
      counters: opened.counters,
      onGone: _dropCounterKeys,
      streamerMode: streamerMode,
    );
    if (hotkeys case final hotkeys?) {
      keptCounters!.dropNamesWithout(hotkeys.choices.hasKeyFor);
    }
    hotkeys?.isSignedIn = true;
    _settingsSync = SettingsSync(opened, settings);
    opened.start();
    streamLog.open(
      '$address ${account.id}',
      titleOf: (id) => switch (opened.streams.find(id)?.body) {
        '' => null,
        final title => title,
      },
    );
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
    if (_isSigningOut || session == null) return;
    final accountId = session?.account.id;
    if (end case SessionEnd.deleted || SessionEnd.deletedElsewhere) {
      CallVolumes.forget(settings);
      PeoplePlaces.forget(settings);
      gameSwitcher?.forgetPeople();
      if (session case final session?) {
        MyGames.forget(settings, session.account.id);
        settings.countersWithKeys(session.account.id).forEach(_dropCounterKeys);
        SteamLink.forget(settings, session.account.id);
        settings
          ..saveWhispers(session.account.id, const [])
          ..forgetCounters(session.account.id)
          ..setStartPlace(session.signedInId, null);
        _forgetForms(session);
        unawaited(session.sectionDrafts.erase());
      }
    }
    loginToOffer = switch (end) {
      SessionEnd.loginEnded ||
      SessionEnd.accountTied => (address: session!.address, needsCode: false),
      SessionEnd.loginChanged => (address: session!.address, needsCode: true),
      _ => null,
    };
    unawaited(
      _close(isByPerson: end == SessionEnd.deleted, switch (end) {
        SessionEnd.signedOut => 'You were signed out. Sign in to go on.',
        SessionEnd.loginEnded =>
          'You are signed out, because your login service ended this sign-in. '
              "If you can't sign in again, ask whoever runs it.",
        SessionEnd.accountTied =>
          'You are signed out, because this account was tied to a login service '
              'on another device. Its Null9 password no longer works. If that '
              "wasn't you, tell the person who runs the server.",
        SessionEnd.loginChanged =>
          'You are signed out, because this server has a new login service. To '
              'get back into your account, you need a code from the person who '
              'runs it.',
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
    // Not before, because the session still says where it is until it is closed.
    if (end case SessionEnd.deleted || SessionEnd.deletedElsewhere
        when accountId != null) {
      VisitedPlaces.forget(settings, accountId);
    }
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
    final counters = keptCounters;
    keptCounters = null;
    hotkeys?.isSignedIn = false;
    _settingsSync?.dispose();
    starter.use(null);
    notice = reason;
    notifyListeners();
    // Before the end of the session ends a stream, which would be counted.
    streamLog.close();
    // Before anything that can fail.
    if (isByPerson) {
      _forgetForms(closing);
      SteamLink.forget(settings, closing.account.id);
    }
    final directEnd = _closeDirect(closing, erases: isByPerson);
    final draftsEnd = isByPerson
        ? closing.sectionDrafts.erase()
        : Future.value(true);
    try {
      counters?.dispose();
      closing.steam?.cancel();
      closing.dispose();
      // Another account can't see what stays, but their own can once they are back.
      if (!isByPerson) {
        plex?.close();
        seerr?.close();
      }
      openRun.close();
      gameSwitcher?.close();
    } finally {
      // Whatever went wrong there, nothing of the person may stay behind.
      await _forget(reason, directEnd, draftsEnd, isByPerson: isByPerson);
    }
    return !_isSaved;
  }

  void _forgetForms(Session session) {
    session.areFormsErased = true;
    settings.forgetFormDrafts(session.signedInId);
  }

  /// Deletes what a session leaves on this device, and says what could not go.
  Future<void> _forget(
    String? reason,
    Future<bool> directEnd,
    Future<bool> draftsEnd, {
    required bool isByPerson,
  }) async {
    // It says when this device was in a call.
    if (isByPerson) unawaited(_log.clear());
    // Nobody has to connect Steam to sign out, so that asks nothing of the key store.
    final steamKey = _steamKey?.wasSaved ?? false ? _steamKey : null;
    final isDirectGone = await directEnd;
    final left = [
      if (!isDirectGone)
        'Your private messages could not be deleted from this device.',
      if (!await draftsEnd)
        "A text for the game shelf that you didn't save could not be erased from "
            "the system's key store.",
      if (isByPerson && !await _erase(steamKey))
        "Your Steam key could not be erased from the system's key store. Cancel it "
            "on Steam's page for keys.",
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
  }

  /// Answers whether nothing is left that should go.
  Future<bool> _closeDirect(Session closing, {required bool erases}) async {
    var isGone = true;
    // Whatever goes wrong here, the rest of the sign-out has to go on.
    try {
      await closing.closeDirect(erases: erases);
    } on Object {
      isGone = false;
    }
    if (!erases) return true;
    try {
      // Also if they were never opened, and once more if that went wrong.
      return await eraseDirect?.call(closing.address, closing.signedInId) ??
          isGone;
    } on Object {
      return false;
    }
  }

  Future<bool> _eraseLeftBehind(ServerAddress server, String accountId) async {
    final isKeyGone = await _erase(_deviceKeys?.of(server, accountId));
    final areMessagesGone = await eraseDirect?.call(server, accountId) ?? true;
    return isKeyGone && areMessagesGone;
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
    keptCounters?.dispose();
    _isDisposed = true;
    newVisit?.dispose();
    visit?.dispose();
    _settingsSync?.dispose();
    starter.dispose();
    session?.dispose();
    gameSwitcher?.dispose();
    programs?.dispose();
    openRun.dispose();
    streamLog.dispose();
    streamerMode.dispose();
    super.dispose();
  }
}
