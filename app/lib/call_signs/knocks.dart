import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../state/session.dart';

/// Why someone can't just join a call, but can ask the people inside.
enum KnockReason { mayNotJoin, isFull }

/// Where this person's own knock stands.
enum KnockPhase {
  waiting,
  letIn,

  /// Nobody let them in. It never says more, so that nobody learns who refused.
  unanswered,

  /// They were let in, and did not join in time.
  tooLate,

  /// The call ended before they joined it.
  callOver,

  /// They were in the call for one visit.
  left,
}

/// Seconds that count down to nothing.
class Countdown extends ValueNotifier<int> {
  Countdown(int seconds, void Function() onEnd) : super(seconds) {
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // A device that slept counts all of them at once.
      value = (seconds - timer.tick).clamp(0, seconds);
      if (value > 0) return;
      timer.cancel();
      onEnd();
    });
  }

  late final Timer _timer;

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }
}

class OwnKnock {
  OwnKnock._(this.channelId, this.phase, {this.by, this.left});

  /// How long a knock waits, and how long someone who was let in has to join.
  static const seconds = 2 * 60;

  final String channelId;
  final KnockPhase phase;

  /// The name of who let them in.
  final String? by;

  /// Until [phase] ends. Null if it doesn't end by itself.
  final Countdown? left;
}

/// Someone who knocks on the call that this device is in.
class HeardKnock {
  HeardKnock._(this.knock, this._left);

  final Knock knock;
  final Countdown _left;

  /// Whether the last try to let them in failed.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  /// Whether the server is being asked to let them in.
  bool get isLetIn => _isLetIn;
  bool _isLetIn = false;

  /// Whether this person put it away. Nobody else is told.
  bool _isAway = false;
}

/// Something to tell this person about, wherever they are.
sealed class KnockNews {}

class SomeoneKnocks extends KnockNews {
  SomeoneKnocks(this.knock);

  final Knock knock;
}

class WasLetIn extends KnockNews {
  WasLetIn(this.channel, this.by);

  final Channel channel;
  final String by;
}

/// Knocking on voice channels, from both sides of the door.
///
/// Being let in joins nothing by itself. "Not now" stays in here: the server is not asked,
/// so that the person outside can't learn of it.
class Knocks extends ChangeNotifier {
  Knocks(this._session) {
    _session.addListener(_update);
    _session.calls.state.addListener(_update);
  }

  final Session _session;
  Null9Api get _api => _session.api;

  static const _pauseSeconds = 5 * 60;
  static const _noteTime = Duration(seconds: 5);

  final _news = StreamController<KnockNews>.broadcast();
  Stream<KnockNews> get news => _news.stream;

  bool _isDisposed = false;

  // Outside.

  /// The knock that this person made last, or the visit that came of it.
  OwnKnock? _own;

  /// The private channel that this person visits now.
  String? _visited;

  /// Whether the server is being asked right now.
  bool get isAsking => _isAsking;
  bool _isAsking = false;

  /// Why the last knock did not get through.
  String? problemAt(String channelId) =>
      _problem?.channelId == channelId ? _problem!.text : null;
  ({String channelId, String text})? _problem;

  /// Why this person can't just join [channel], where they can knock instead. Null
  /// everywhere else, and on servers that know no knocking.
  KnockReason? reasonAt(Channel channel) {
    if (!_session.triesLater ||
        channel.kind != ChannelKind.voice ||
        channel.allowsVisitors == null ||
        channel.isTakenOut ||
        _session.isTimedOutAt(channel.id)) {
      return null;
    }
    if (!channel.may('connect')) {
      return channel.allowsVisitors! ? KnockReason.mayNotJoin : null;
    }
    final most = channel.temporary?.maxPeople;
    final inside = _session.callersAnywhere(channel.id);
    return most != null &&
            inside.length >= most &&
            // On another device of theirs.
            !inside.containsKey(_session.account.id)
        ? KnockReason.isFull
        : null;
  }

  /// This person's own knock at [channelId], if there is anything to say about it.
  OwnKnock? ownAt(String channelId) =>
      _own?.channelId == channelId ? _own : null;

  Future<void> knock(Channel channel, String message) async {
    if (_isAsking) return;
    final before = _own;
    _isAsking = true;
    _problem = null;
    notifyListeners();
    try {
      // Only one at a time, so that nobody waits for someone who went elsewhere.
      if (before != null &&
          before.phase == KnockPhase.waiting &&
          before.channelId != channel.id) {
        await _api.takeKnockBack(before.channelId);
      }
      await _api.knock(channel.id, message: message);
      if (_isDisposed) return;
      _wait(channel.id, OwnKnock.seconds);
    } on ApiException catch (error) {
      if (_isDisposed) return;
      _problem = (channelId: channel.id, text: error.message);
    } finally {
      _isAsking = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  void _wait(String channelId, int seconds) => _setOwn(
    channelId,
    KnockPhase.waiting,
    seconds: seconds,
    onEnd: () => _setOwn(
      channelId,
      KnockPhase.unanswered,
      seconds: _pauseSeconds,
      onEnd: () => _setOwn(null, null),
    ),
  );

  /// Ends the wait, or says no to being let in. The visit then ends by itself.
  Future<void> takeBack() async {
    final own = _own;
    if (own == null) return;
    _setOwn(null, null);
    if (own.phase != KnockPhase.waiting) return;
    try {
      await _api.takeKnockBack(own.channelId);
    } on ApiException {
      // It ends by itself, and this person sees nothing of it any more.
    }
  }

  void _setOwn(
    String? channelId,
    KnockPhase? phase, {
    String? by,
    int? seconds,
    VoidCallback? onEnd,
  }) {
    final old = _own?.left;
    _own = channelId == null || phase == null
        ? null
        : OwnKnock._(
            channelId,
            phase,
            by: by,
            left: seconds == null ? null : Countdown(seconds, onEnd!),
          );
    notifyListeners();
    // Widgets listen until the next frame.
    if (old != null) _drop(old);
  }

  void _drop(Countdown left) {
    left._timer.cancel();
    scheduleMicrotask(left.dispose);
  }

  void onLetIn(
    String channelId, {
    required String by,
    required int secondsLeft,
  }) {
    final own = _own;
    // Another device of theirs knocked, or this one took it back a moment ago.
    if (!_session.triesLater ||
        own == null ||
        own.channelId != channelId ||
        own.phase != KnockPhase.waiting) {
      return;
    }
    final name = _session.nameOf(by, serverId: _session.serverIdOf(channelId));
    _setOwn(
      channelId,
      KnockPhase.letIn,
      by: name,
      seconds: secondsLeft,
      onEnd: () => _setOwn(channelId, KnockPhase.tooLate),
    );
    if (_session.loadedChannel(channelId) case final channel?) {
      _news.add(WasLetIn(channel, name));
    }
  }

  // Inside.

  final List<HeardKnock> _heard = [];
  String? _callId;
  Object? _listing;

  /// Who knocks on this person's call and was not put away, the first one first.
  List<HeardKnock> get heard => [
    for (final one in _heard)
      if (!one._isAway) one,
  ];

  /// Who let whom in, when that was not this person.
  String? get note => _note;
  String? _note;
  Timer? _noteEnd;

  int _pages = 0;

  /// Whether a page of the call shows [heard], so that nothing else has to.
  bool get isPageOpen => _pages > 0;

  /// A page of the call opened, or closed.
  void countPage({required bool isOpen}) {
    _pages += isOpen ? 1 : -1;
    // Pages come and go while widgets are built.
    scheduleMicrotask(() {
      if (!_isDisposed) notifyListeners();
    });
  }

  /// Whether there is anything to show to the people inside.
  bool get hasNews => heard.isNotEmpty || _note != null;

  /// Whether this person may let others in to the call they are in.
  bool get _isHost =>
      _session.triesLater &&
      _session.callChannel?.allowsVisitors != null &&
      !_session.isVisiting &&
      _session.callersInCall[_session.account.id]?.letInBy == null &&
      switch (_session.calls.state.value.phase) {
        CallPhase.inCall || CallPhase.reconnecting => true,
        CallPhase.idle || CallPhase.joining => false,
      };

  void onKnock(String channelId, Knock knock) {
    if (!_isHost || channelId != _session.callChannel?.id) return;
    if (_add(knock)) _news.add(SomeoneKnocks(knock));
    notifyListeners();
  }

  /// Whether it is a new one.
  bool _add(Knock knock) {
    if (_heard.any((one) => one.knock.userId == knock.userId)) return false;
    _heard.add(
      HeardKnock._(
        knock,
        Countdown(knock.secondsLeft, () => _forget(knock.userId)),
      ),
    );
    return true;
  }

  HeardKnock? _forget(String userId) {
    final at = _heard.indexWhere((one) => one.knock.userId == userId);
    if (at < 0) return null;
    final one = _heard.removeAt(at);
    _drop(one._left);
    notifyListeners();
    return one;
  }

  void onEnded(String channelId, String userId, {String? by}) {
    if (channelId != _callId) return;
    final one = _forget(userId);
    if (one == null || one._isAway || by == null || by == _session.account.id) {
      return;
    }
    final name = _session.nameOf(by, serverId: _session.callServerId);
    _note = '$name let ${one.knock.name} in';
    _noteEnd?.cancel();
    _noteEnd = Timer(_noteTime, () {
      _note = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void notNow(String userId) {
    for (final one in _heard) {
      if (one.knock.userId == userId) one._isAway = true;
    }
    notifyListeners();
  }

  Future<void> letIn(String userId) async {
    final channelId = _callId;
    final one = _heard.where((one) => one.knock.userId == userId).firstOrNull;
    if (channelId == null || one == null || one._isLetIn) return;
    one
      .._isLetIn = true
      .._hasFailed = false;
    notifyListeners();
    try {
      await _api.letIn(channelId, userId);
      if (!_isDisposed && _heard.contains(one)) _forget(userId);
    } on ApiException catch (error) {
      if (_isDisposed || !_heard.contains(one)) return;
      if (error.problem == ApiProblem.conflict) {
        // The news about who was faster can come after this answer.
        Timer(const Duration(seconds: 1), () {
          if (!_isDisposed && _heard.contains(one)) _forget(userId);
        });
        return;
      }
      one
        .._isLetIn = false
        .._hasFailed = true;
      notifyListeners();
    }
  }

  /// Asks who knocked before this device was in the call, or while it had no connection.
  Future<void> _list() async {
    final channelId = _callId;
    if (channelId == null) return;
    final listing = _listing = Object();
    try {
      final knocks = await _api.knocks(channelId);
      if (_isDisposed || listing != _listing || channelId != _callId) return;
      final now = {for (final knock in knocks) knock.userId};
      for (final one in [..._heard]) {
        if (!now.contains(one.knock.userId)) _forget(one.knock.userId);
      }
      for (final knock in knocks) {
        if (_add(knock)) _news.add(SomeoneKnocks(knock));
      }
      notifyListeners();
    } on ApiException {
      // Those who knock from now on still show.
    }
  }

  /// The server doesn't send again what this device missed.
  void reconnected() {
    unawaited(_list());
    unawaited(_askAboutOwn());
  }

  Future<void> _askAboutOwn() async {
    final own = _own;
    if (own == null || own.phase != KnockPhase.waiting) return;
    try {
      final now = await _api.ownKnock(own.channelId);
      if (_isDisposed || _own != own) return;
      switch (now) {
        case null:
          // The server may have started again, and forgotten it. It looks like any other
          // knock that nobody answered.
          break;
        case (letInBy: null, :final secondsLeft):
          _wait(own.channelId, secondsLeft);
        case (letInBy: final by?, :final secondsLeft):
          onLetIn(own.channelId, by: by, secondsLeft: secondsLeft);
      }
    } on ApiException {
      // The wait goes on.
    }
  }

  void _update() {
    if (_isDisposed) return;
    _updateOwn();
    final id = _isHost ? _session.callChannel?.id : null;
    if (id == _callId) return;
    _callId = id;
    _noteEnd?.cancel();
    _note = null;
    for (final one in _heard) {
      _drop(one._left);
    }
    _heard.clear();
    notifyListeners();
    unawaited(_list());
  }

  void _updateOwn() {
    final here = _session.callChannel?.id;
    if (_visited case final visited? when visited != here) {
      _visited = null;
      _setOwn(visited, KnockPhase.left);
    }
    if (here != null && _session.isVisiting) _visited = here;
    final own = _own;
    if (own == null) return;
    if (own.channelId == here) return _setOwn(null, null);
    if (own.phase != KnockPhase.letIn) return;
    // A full channel that is empty now has room.
    if (_session.loadedChannel(own.channelId)?.may('connect') == false &&
        _session.callersAnywhere(own.channelId).isEmpty) {
      _setOwn(own.channelId, KnockPhase.callOver);
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session.removeListener(_update);
    _session.calls.state.removeListener(_update);
    _noteEnd?.cancel();
    _own?.left?.dispose();
    for (final one in _heard) {
      one._left.dispose();
    }
    unawaited(_news.close());
    super.dispose();
  }
}
