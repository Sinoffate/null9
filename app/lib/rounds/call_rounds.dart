import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../state/session.dart';
import 'round.dart';

/// Something to tell the person about the ready check of their call.
enum RoundNews { asked, everyoneReady, timeUp, stopped }

/// The round of the call that this device is in, such as a ready check. The server has it, and
/// tells everyone in the call about each change.
class CallRounds extends ChangeNotifier {
  CallRounds(this._session) {
    _session.addListener(refresh);
    _session.liveStatus.addListener(_onLive);
    _session.calls.state.addListener(_onCall);
  }

  /// How long the end of a round stays on screen.
  static const _shownAfter = {
    RoundEnd.everyoneReady: Duration(seconds: 10),
    RoundEnd.timeUp: Duration(minutes: 1),
    RoundEnd.stopped: Duration(seconds: 10),
  };
  static const _tryAgain = Duration(seconds: 3);
  static const _mostTries = 5;

  /// More names than this are a number.
  static const _mostNames = 3;

  final Session _session;
  final _news = StreamController<RoundNews>.broadcast(sync: true);
  final _secondsLeft = ValueNotifier(0);

  Round? _round;
  String? _channelId;

  /// What this person said, until the server says it too.
  bool? _saying;

  /// Changes with each message, so that an older answer to a question can't replace it.
  int _heard = 0;
  Timer? _second;
  Timer? _closing;
  Timer? _again;
  bool _wasInCall = false;
  bool _isDisposed = false;

  /// What to say or play now.
  Stream<RoundNews> get news => _news.stream;

  /// Changes once a second.
  ValueListenable<int> get secondsLeft => _secondsLeft;

  /// The round to show, also for a moment after its end.
  Round? get round => _session.triesLater ? _round : null;

  bool get isOpen => round != null && round!.end == null;

  /// Whether this person is asked and has not answered.
  bool get isWaitingForMe =>
      isOpen && round!.ready.containsKey(_me) && !isReady;

  /// Whether this person is ready.
  bool get isReady => _saying ?? _round?.ready[_me] ?? false;

  bool get isMine => round?.startedBy == _me;

  bool get mayStop =>
      isOpen &&
      (isMine || (_session.callChannel?.may('move_members') ?? false));

  /// Whether the server can still say that something changed.
  bool get isConnected =>
      _session.liveStatus.value.isConnected &&
      _session.calls.state.value.phase != CallPhase.reconnecting;

  /// Whether the server of the call and this version of the app have ready checks at all.
  bool get isOffered =>
      _session.triesLater && _session.callHasRound(Round.readyCheck);

  /// Why nobody can start one now. Null if this person can.
  String? get whyNotStart => _session.callersInCall.length < 2
      ? 'You are the only one here'
      : !isOpen
      ? null
      : !round!.isReadyCheck
      ? 'Something else is still going on in this call'
      : isMine
      ? 'Your ready check is still open'
      : "$starter's ready check is still open";

  String get _me => _session.account.id;

  String nameOf(String id) => id == _me ? 'You' : realNameOf(id);

  String realNameOf(String id) => id == _me
      ? _session.account.displayName
      : _session.nameOf(id, serverId: _session.callServerId);

  /// The name of the person who asks.
  String get starter => _round == null ? '' : nameOf(_round!.startedBy);

  /// Everyone who is asked. This person is first, and the others stand by name.
  List<String> get people => [...?round?.ready.keys]
    ..sort((a, b) {
      if (a == _me || b == _me) return a == _me ? -1 : 1;
      final byName = nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
      return byName != 0 ? byName : a.compareTo(b);
    });

  bool isPersonReady(String id) =>
      id == _me ? isReady : round?.ready[id] ?? false;

  List<String> get missing => [
    for (final id in people)
      if (!isPersonReady(id)) id,
  ];

  int get readyCount => people.length - missing.length;

  /// Such as "3 of 6 are ready".
  String get countInWords =>
      '$readyCount of ${people.length} ${readyCount == 1 ? 'is' : 'are'} ready';

  /// Such as "Waiting for Orrin and Vee".
  String get waitingInWords => missing.length > _mostNames
      ? 'Waiting for ${missing.length} people'
      : 'Waiting for ${namesInWords([for (final id in missing) nameOf(id)])}';

  /// Such as "Orrin did not answer".
  String get _missedInWords {
    final names = [for (final id in missing) nameOf(id)];
    final who = names.length > _mostNames
        ? '${names.first} and ${names.length - 1} others'
        : namesInWords(names);
    return '$who did not answer';
  }

  /// What there is to say about the end. Null while it goes on.
  String? get endInWords => switch (round?.end) {
    null => null,
    RoundEnd.everyoneReady => 'Everyone is ready',
    RoundEnd.timeUp => _missedInWords,
    RoundEnd.stopped => switch (round!.endedBy) {
      final by? => '${nameOf(by)} ended the ready check',
      null => 'The ready check ended, because nobody else is here',
    },
  };

  /// Asks everyone in the call. Answers with what went wrong, if anything did.
  Future<String?> start() async {
    final channelId = _session.callChannel?.id;
    if (channelId == null) return 'You are not in a call any more.';
    return _attempt(() async {
      final heard = _heard;
      final round = await _session.api.startReadyCheck(channelId);
      if (heard == _heard && channelId == _channelId) _show(round);
    });
  }

  /// Says that this person is ready, or takes it back.
  Future<String?> say({required bool isReady}) async {
    final round = this.round;
    final channelId = _channelId;
    if (!isOpen || channelId == null || isReady == this.isReady) return null;
    _saying = isReady;
    notifyListeners();
    final problem = await _attempt(
      () => _session.api.sayReady(channelId, round!.id, isReady: isReady),
    );
    if (problem != null && !_isDisposed) {
      _saying = null;
      notifyListeners();
    }
    return problem;
  }

  Future<String?> stop() async {
    final round = this.round;
    final channelId = _channelId;
    if (!isOpen || channelId == null) return null;
    return _attempt(() => _session.api.stopRound(channelId, round!.id));
  }

  Future<String?> _attempt(Future<void> Function() what) async {
    try {
      await what();
      return null;
    } on ApiException catch (error) {
      return error.message;
    }
  }

  /// Puts away a round that is over.
  void close() {
    if (!isOpen) _clear();
  }

  /// Takes what the server said about the round of a channel.
  void hear(String channelId, Round round) {
    if (channelId != _channelId) return;
    _heard++;
    _show(round);
  }

  /// Looks again at which call this device is in, and whether rounds are shown at all.
  void refresh() {
    if (_isDisposed) return;
    final channelId = _session.callChannel?.id;
    if (channelId != _channelId) {
      _channelId = channelId;
      _wasInCall = false;
      _heard++;
      _again?.cancel();
      _clear();
      _onCall();
    }
    if (_round != null) notifyListeners();
  }

  void _onCall() {
    final phase = _session.calls.state.value.phase;
    final isIn = _channelId != null && phase == CallPhase.inCall;
    if (isIn == _wasInCall) return;
    _wasInCall = isIn;
    if (isIn) unawaited(load());
    notifyListeners();
  }

  void _onLive() {
    if (_wasInCall && _session.liveStatus.value.isConnected) unawaited(load());
    notifyListeners();
  }

  /// Asks the server for the round, for example after a lost connection.
  Future<void> load({int tries = 1}) async {
    _again?.cancel();
    final channelId = _channelId;
    if (channelId == null || !_session.callHasRound(Round.readyCheck)) return;
    final heard = _heard;
    try {
      final round = await _session.api.round(channelId);
      if (_isDisposed || heard != _heard || channelId != _channelId) return;
      if (round != null) return _show(round);
      // One that ended is not there either, but stays on screen for its time.
      if (_round?.end == null) _clear();
    } on ApiException {
      // The server may not know yet that this device is back in the call.
      if (_isDisposed || channelId != _channelId || heard != _heard) return;
      if (tries < _mostTries) {
        _again = Timer(_tryAgain, () => unawaited(load(tries: tries + 1)));
      } else if (_secondsLeft.value == 0) {
        _clear();
      }
    }
  }

  void _show(Round round) {
    if (_isDisposed) return;
    final before = _round;
    final isNew = before?.id != round.id;
    if (isNew || round.end != null || round.ready[_me] == _saying) {
      _saying = null;
    }
    // They know, because they did it.
    if (round.end == RoundEnd.stopped && round.endedBy == _me) return _clear();
    if (!isNew && before!.end != null) return;
    _round = round;
    _closing?.cancel();
    _second?.cancel();
    if (round.end case final end?) {
      _secondsLeft.value = 0;
      _closing = Timer(_shownAfter[end]!, _clear);
    } else {
      _secondsLeft.value = round.secondsLeft;
      _second = Timer.periodic(const Duration(seconds: 1), _count);
    }
    notifyListeners();
    final news = switch (round.end) {
      _ when !round.isReadyCheck || !_session.triesLater => null,
      RoundEnd.everyoneReady => RoundNews.everyoneReady,
      RoundEnd.timeUp => RoundNews.timeUp,
      RoundEnd.stopped => RoundNews.stopped,
      null => isNew && isWaitingForMe ? RoundNews.asked : null,
    };
    if (news != null) _news.add(news);
  }

  void _count(Timer timer) {
    if (_secondsLeft.value > 0) _secondsLeft.value--;
    if (_secondsLeft.value > 0) return;
    timer.cancel();
    // The server says how it ended. If that got lost, there is nothing left to show.
    _again?.cancel();
    _again = Timer(_tryAgain, () => unawaited(load()));
  }

  void _clear() {
    _second?.cancel();
    _closing?.cancel();
    _saying = null;
    if (_round == null) return;
    _round = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _second?.cancel();
    _closing?.cancel();
    _again?.cancel();
    _session.removeListener(refresh);
    _session.liveStatus.removeListener(_onLive);
    _session.calls.state.removeListener(_onCall);
    unawaited(_news.close());
    _secondsLeft.dispose();
    super.dispose();
  }
}
