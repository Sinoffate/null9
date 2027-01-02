import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/network_changes.dart';
import '../call/call_key_link.dart';
import '../terminal/terminal_socket.dart';
import '../voice_input/voice_input.dart';
import 'guest_server.dart';
import 'guest_session.dart';
import 'models.dart';

/// How far someone is with a pass.
enum VisitStep {
  /// Whether to contact the address in the link is still the person's to say.
  asking,

  /// The server was asked what the pass is for.
  looking,

  /// The person sees that, and types a name.
  offered,

  /// The pass is being used.
  joining,

  /// They are a guest now, in the call or on their way into it.
  inCall,

  /// They were a guest when the app closed, and still can be.
  waiting,

  /// Nothing of the pass is left on this device.
  over,
}

/// Why a guest can't come in.
enum VisitProblem {
  /// The pass was used up or has ended, or the link is wrong.
  notValid,

  /// The server is too old for guests, or whoever runs it wants none.
  noGuests,
  notReached,
  tooOften,

  /// No member is in the call yet.
  nobodyThere,
  isFull,
  nameTaken,
  refused,
}

/// How being a guest ended.
enum VisitEnd {
  /// The person left.
  left,

  /// The time of the pass was over.
  expired,

  /// The same, while the app was closed.
  expiredMeanwhile,

  /// Someone ended the pass, or took the guest out.
  ended,

  /// Only guests were left in the call.
  alone,
}

/// Something that a guest should know about the end of their pass.
@immutable
sealed class VisitNotice {
  const VisitNotice();
}

/// The pass ends in five minutes.
class EndsSoon extends VisitNotice {
  const EndsSoon();
}

/// The pass ends within the next minute.
class EndsNow extends VisitNotice {
  const EndsNow(this.seconds);
  final int seconds;
  @override
  bool operator ==(Object other) =>
      other is EndsNow && other.seconds == seconds;
  @override
  int get hashCode => seconds.hashCode;
}

/// Every member has left the call. The server ends it for the guests after a minute.
class IsAlone extends VisitNotice {
  const IsAlone(this.seconds);
  final int seconds;
  @override
  bool operator ==(Object other) =>
      other is IsAlone && other.seconds == seconds;
  @override
  int get hashCode => Object.hash(IsAlone, seconds);
}

/// What a visit needs from the rest of the app.
class VisitTools {
  const VisitTools({
    required this.makeApi,
    required this.connect,
    required this.voice,
    required this.store,
    required this.makeRoom,
    this.connectTerminal,
    this.networks,
    this.now = DateTime.now,
  });

  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connect;
  final VoiceInput voice;

  /// Keeps the one stay that there can be. Null keeps it in memory only.
  final SecretStore? store;

  /// Leaves every other call of this device.
  final Future<void> Function() makeRoom;

  /// Opens the connection of a terminal that someone shows. Null where that can't be.
  final Future<TerminalSocket?> Function(
    ServerAddress address,
    String token,
    String groupId,
  )?
  connectTerminal;

  /// Says when this device went to another network. Null where nothing looks.
  final NetworkChanges? networks;
  final DateTime Function() now;
}

/// Being a guest, from opening the link of a pass until nothing of it is left here.
class GuestVisit extends ChangeNotifier {
  /// For a link that someone opened. Nothing is sent before [goOn].
  GuestVisit(GuestLink this.link, this._tools)
    : address = link.address,
      _step = VisitStep.asking;

  /// For what the key store still has from last time.
  GuestVisit._again(GuestStay this._stay, this._key, this._tools)
    : link = null,
      address = _stay.address,
      _step = VisitStep.waiting;

  /// What is left from last time, or null. A pass that ended meanwhile is erased.
  static Future<GuestVisit?> lastOne(VisitTools tools) async {
    final String? saved;
    try {
      saved = await tools.store?.load();
    } on SecretStoreException {
      // It can still be there, and is looked for again with the next start.
      return null;
    }
    if (saved == null) return null;
    final (stay, key) = switch (GuestStay.decode(saved)) {
      final found? => found,
      null => (null, null),
    };
    if (stay == null) {
      await _erase(tools.store);
      return null;
    }
    final visit = GuestVisit._again(stay, key, tools);
    if (stay.expiresAt.isAfter(tools.now())) {
      visit._watchClock();
    } else {
      visit._finish(VisitEnd.expiredMeanwhile);
    }
    return visit;
  }

  static const _lookAgain = Duration(seconds: 5);
  static const _warnBefore = Duration(minutes: 5);
  static const _aloneFor = Duration(minutes: 1);
  static const _waitForServer = Duration(seconds: 5);

  /// Null once the app was closed since. Only the server's hash of the code is left then.
  final GuestLink? link;
  final ServerAddress address;
  final VisitTools _tools;

  VisitStep get step => _step;
  VisitStep _step;

  /// What the pass is for. Known from [VisitStep.offered] on.
  GuestOffer? get offer => _offer;
  GuestOffer? _offer;

  VisitProblem? get problem => _problem;
  VisitProblem? _problem;

  /// What the server said about [VisitProblem.refused].
  String? get problemText => _problemText;
  String? _problemText;

  GuestStay? get stay => _stay;
  GuestStay? _stay;

  /// This device's key for the call. It goes to the key store with [stay].
  String? _key;

  /// Everything about the call. Null outside [VisitStep.inCall].
  GuestSession? get session => _session;
  GuestSession? _session;

  /// Whether the call on this device is that of a guest, also while it still ends.
  bool get holdsCall => _holdsCall;
  bool _holdsCall = false;

  VisitEnd? get end => _end;
  VisitEnd? _end;

  /// Whether the system's key store would not erase what it has from the pass.
  bool get couldNotErase => _couldNotErase;
  bool _couldNotErase = false;

  /// Whether the link lets someone in after this person left. Null while that is not known.
  bool? get stillWorks => _stillWorks;
  bool? _stillWorks;

  /// What to say about the end of the pass now.
  VisitNotice? get notice => _notice;
  VisitNotice? _notice;
  bool _hasSeenEndsSoon = false;
  bool _hasSeenEndsNow = false;
  DateTime? _aloneSince;

  Null9Api? _api;
  Timer? _poll;
  Timer? _clock;
  bool _isDisposed = false;

  bool get isOver => _step == VisitStep.over;

  void _go(VisitStep step) {
    _step = step;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  /// Contacts the server for the first time.
  Future<void> goOn() async {
    if (_step != VisitStep.asking && _problem == null) return;
    _problem = null;
    _go(VisitStep.looking);
    _api ??= _tools.makeApi(address);
    await _look();
  }

  /// Otherwise an answer about the pass comes too late to matter.
  bool get _isLooking =>
      _step == VisitStep.looking || _step == VisitStep.offered;

  Future<void> _look() async {
    try {
      final found = await _api!.guests.look(link!.code);
      if (_isDisposed || !_isLooking) return;
      _offer = found;
      if (_problem case VisitProblem.nobodyThere || null) {
        _problem = found.isSomeoneThere ? null : VisitProblem.nobodyThere;
      }
      if (_step == VisitStep.looking) _step = VisitStep.offered;
      notifyListeners();
    } on ApiException catch (error) {
      if (_isDisposed || !_isLooking) return;
      final problem = _problemOf(error);
      // What was on screen stays while the server is slow or away.
      if (_step == VisitStep.looking || problem == VisitProblem.notValid) {
        _say(problem, error);
      }
    }
    _poll?.cancel();
    if (_step == VisitStep.offered && _problem != VisitProblem.notValid) {
      _poll = Timer(_lookAgain, _look);
    }
  }

  void _say(VisitProblem problem, ApiException error) {
    _problem = problem;
    _problemText = error.message;
    notifyListeners();
  }

  static VisitProblem _problemOf(ApiException error) => switch (error.problem) {
    ApiProblem.passNotValid => VisitProblem.notValid,
    // An older server does not know the address.
    ApiProblem.guestsOff ||
    ApiProblem.notFound ||
    ApiProblem.signedOut => VisitProblem.noGuests,
    ApiProblem.offline || ApiProblem.notNull9 => VisitProblem.notReached,
    ApiProblem.tooFast => VisitProblem.tooOften,
    ApiProblem.nobodyThere => VisitProblem.nobodyThere,
    ApiProblem.tooManyGuests => VisitProblem.isFull,
    ApiProblem.nameInUse => VisitProblem.nameTaken,
    _ => VisitProblem.refused,
  };

  /// The person typed another name since [VisitProblem.nameTaken].
  void changedName() {
    if (_problem case VisitProblem.nameTaken || VisitProblem.refused) {
      _problem = null;
      notifyListeners();
    }
  }

  /// Uses the pass, and joins the call with the microphone off.
  Future<void> join(String name) async {
    final offer = _offer;
    if (_step != VisitStep.offered || offer == null) return;
    _problem = null;
    _poll?.cancel();
    _go(VisitStep.joining);
    final GuestEntry entry;
    try {
      entry = await _api!.guests.join(link!.code, name);
    } on ApiException catch (error) {
      if (_isDisposed) return;
      _step = VisitStep.offered;
      _say(_problemOf(error), error);
      if (_problem != VisitProblem.notValid) {
        _poll = Timer(_lookAgain, _look);
      }
      return;
    }
    _stay = GuestStay(
      address: address,
      token: entry.token,
      userId: entry.userId,
      sessionId: entry.sessionId,
      channelId: entry.channelId,
      expiresAt: entry.expiresAt,
      serverName: offer.serverName,
      channelName: offer.channelName,
      madeBy: offer.madeBy,
      name: name.trim(),
      maySpeak: offer.maySpeak,
    );
    if (_isDisposed) return _tellServer();
    await _enter();
  }

  /// Goes on where the app was closed, with the microphone off.
  Future<void> goBack() async {
    if (_step == VisitStep.waiting) await _enter();
  }

  Future<void> _enter() async {
    final stay = _stay!;
    final api = (_api ??= _tools.makeApi(address))..token = stay.token;
    _step = VisitStep.joining;
    _watchClock();
    notifyListeners();
    await _tools.makeRoom();
    if (isOver || _isDisposed) return;
    _holdsCall = true;
    final session = _session = GuestSession(
      guestServer: GuestServer(
        api,
        pass: stay,
        connect: () => _tools.connect(stay.address, stay.token),
      ),
      connectTerminal: (groupId) async =>
          _tools.connectTerminal?.call(stay.address, stay.token, groupId),
      address: stay.address,
      voice: _tools.voice,
      networks: _tools.networks,
      deviceKey: _StayKey(this),
      onPassEnded: () => _finish(_whyEnded()),
      onLeft: () => _finish(VisitEnd.left),
    );
    _step = VisitStep.inCall;
    notifyListeners();
    session.start();
    await _untilConnected(session);
    if (_session == session) await session.enter();
  }

  /// The keys of a call are agreed on over the live connection. Without one, joining says
  /// what is wrong.
  static Future<void> _untilConnected(GuestSession session) async {
    final ready = Completer<void>();
    void look() {
      final isReady =
          session.liveStatus.value.isConnected &&
          session.voiceChannels.isNotEmpty;
      if (isReady && !ready.isCompleted) ready.complete();
    }

    session.addListener(look);
    session.liveStatus.addListener(look);
    look();
    final longest = Timer(_waitForServer, () {
      if (!ready.isCompleted) ready.complete();
    });
    await Future.any([ready.future, session.ended]);
    longest.cancel();
    session.removeListener(look);
    session.liveStatus.removeListener(look);
  }

  void _watchClock() {
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _tick();
  }

  void _tick() {
    final stay = _stay;
    if (stay == null || isOver) return;
    final now = _tools.now();
    final left = stay.expiresAt.difference(now);
    // By this device's own clock, so also without the server.
    if (left <= Duration.zero) return _finish(VisitEnd.expired);
    _aloneSince = (_session?.guestServer.isWithoutMembers ?? false)
        ? _aloneSince ?? now
        : null;
    final VisitNotice? notice;
    if (_step != VisitStep.inCall) {
      notice = null;
    } else if (_aloneSince case final since?) {
      final rest = _aloneFor - now.difference(since);
      notice = IsAlone(rest.isNegative ? 0 : _seconds(rest));
    } else if (left <= const Duration(minutes: 1)) {
      notice = _hasSeenEndsNow ? null : EndsNow(_seconds(left));
    } else if (left <= _warnBefore && !_hasSeenEndsSoon) {
      notice = const EndsSoon();
    } else {
      notice = null;
    }
    if (notice == _notice) return;
    _notice = notice;
    notifyListeners();
  }

  static int _seconds(Duration left) => (left.inMilliseconds / 1000).ceil();

  /// Puts away that the pass ends in five minutes, or in one. The last minute is said all
  /// the same after the first.
  void dismissNotice() {
    _hasSeenEndsSoon = true;
    if (_notice is EndsNow) _hasSeenEndsNow = true;
    _tick();
  }

  VisitEnd _whyEnded() {
    if (!_stay!.expiresAt.isAfter(_tools.now())) return VisitEnd.expired;
    return _aloneSince == null ? VisitEnd.ended : VisitEnd.alone;
  }

  /// Leaves the call and uses up the pass. Completes once the server knows, or did not
  /// answer in time.
  Future<void> leave() async {
    if (_stay == null) return;
    _finish(VisitEnd.left);
    await _finishing;
  }

  Future<void>? _finishing;

  void _finish(VisitEnd why) {
    if (isOver) return;
    _end = why;
    _notice = null;
    _clock?.cancel();
    _poll?.cancel();
    final session = _session;
    _session = null;
    _step = VisitStep.over;
    _finishing = Future.wait([
      callEnded = _endCall(session),
      if (why == VisitEnd.left) _tellServer(),
    ]);
    notifyListeners();
  }

  /// Completes when nothing of this is left in the calls of this device. The server may be
  /// told for longer. Null before the end.
  Future<void>? callEnded;

  Future<void> _endCall(GuestSession? session) async {
    // First, so that nothing that goes wrong later can keep it.
    final erased = _forget();
    _api?.onSignedOut = null;
    if (session == null) {
      _api?.close();
    } else {
      try {
        // Nobody hears or is heard any more, whatever the server does.
        await session.leaveCall();
      } on Exception {
        // The next call ends what is left of this one.
      }
      // Before anyone else may have the calls of this device, because it still acts on them.
      session.dispose();
    }
    _holdsCall = false;
    notifyListeners();
    await erased;
  }

  /// Says that this person left, and asks whether someone else can still use the pass.
  Future<void> _tellServer() async {
    final stay = _stay;
    if (stay == null) return;
    final api = _tools.makeApi(address)..token = stay.token;
    try {
      await api.guests.leave().timeout(_waitForServer);
    } on Exception {
      // Then the server ends it when it sees nobody in the call, or with the pass.
    }
    if (link?.code case final code? when !_isDisposed) {
      try {
        await api.guests.look(code).timeout(_waitForServer);
        _stillWorks = true;
      } on ApiException catch (error) {
        if (_problemOf(error) == VisitProblem.notValid) _stillWorks = false;
      } on TimeoutException {
        // Nobody asked for more than leaving.
      }
    }
    api.close();
    notifyListeners();
  }

  Future<void> _forget() async {
    _key = null;
    _couldNotErase = !await _erase(_tools.store);
    if (_couldNotErase) notifyListeners();
  }

  static Future<bool> _erase(SecretStore? store) async {
    try {
      await store?.clear();
      return true;
    } on SecretStoreException {
      return !(store?.wasSaved ?? false);
    }
  }

  Future<void> _save() async {
    try {
      await _tools.store?.save(_stay!.encode(_key));
      // The pass can have ended while the store was busy.
      if (isOver) await _forget();
    } on SecretStoreException {
      // Only going on after a restart needs it.
    }
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    if (_stay != null) _finish(VisitEnd.left);
    _isDisposed = true;
    _poll?.cancel();
    _clock?.cancel();
    if (_stay == null) _api?.close();
    super.dispose();
  }
}

/// Keeps the key of this device for the call together with the rest of the stay.
class _StayKey implements SecretStore {
  _StayKey(this._visit);

  final GuestVisit _visit;

  /// Nobody knew this device before, so a key that is missing is no news.
  @override
  bool get wasSaved => false;

  @override
  Future<String?> load() async => _visit._key;

  @override
  Future<void> save(String secret) async {
    if (_visit.isOver) return;
    _visit._key = secret;
    await _visit._save();
  }

  @override
  Future<void> clear() => _visit._forget();
}
