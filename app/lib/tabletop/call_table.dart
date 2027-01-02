import 'dart:async';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import 'dice.dart';
import 'turns.dart';

/// The dice, the game master and the list of turns in the call that this device is in. All of
/// it comes from the server, and nothing is kept on this device.
class CallTable extends ChangeNotifier {
  /// [switches] tells when what the person wants to see of the app may have changed.
  CallTable(
    this._session, {
    this._switches,
    this._retryAfter = const Duration(seconds: 2),
  }) {
    _switches?.addListener(_look);
    _session
      ..addListener(_look)
      ..liveStatus.addListener(notifyListeners);
    _session.calls.state.addListener(_look);
    _listening = [
      _session.tableNews.listen(_hear),
      _session.tableMisses.listen((_) {
        if (isOn) unawaited(_load());
      }),
    ];
    _look();
  }

  final Session _session;
  final Listenable? _switches;

  /// How long to wait after a first failure to load. It doubles with each one.
  final Duration _retryAfter;
  static const _longestWait = Duration(seconds: 30);

  /// As many as the server keeps.
  static const _mostRolls = 50;

  late final List<StreamSubscription<void>> _listening;
  String? _channelId;
  String? _gameMaster;
  TurnList _turns = const TurnList();

  /// The oldest first.
  var _rolls = <DiceRoll>[];
  bool _isLoaded = false;
  bool _hidesRolls = false;
  bool _isDisposed = false;

  /// Counts the loads. Answers from before the latest one no longer fit.
  int _loads = 0;
  Timer? _retry;

  /// What arrived during a load, which can be newer than its answer. Null while none runs.
  List<LiveTable>? _meanwhile;

  String get _me => _session.account.id;

  /// Whether this call has a table that the app shows.
  bool get isOn => _channelId != null;

  /// Whether the server has said what there is.
  bool get isLoaded => _isLoaded;

  /// Whether dice can reach the server right now.
  bool get isConnected => _session.liveStatus.value.isConnected && _isLoaded;

  Channel? get channel => isOn ? _session.callChannel : null;
  String? get gameMaster => _gameMaster;
  TurnList get turns => _turns;

  /// The newest first.
  Iterable<DiceRoll> get rolls => _rolls.reversed;

  /// Each new roll while this device is in the call, but none that was there before.
  Stream<DiceRoll> get fell => _fell.stream;
  final _fell = StreamController<DiceRoll>.broadcast();

  /// Tells when it becomes this person's turn.
  Stream<void> get myTurns => _myTurns.stream;
  final _myTurns = StreamController<void>.broadcast();

  bool get isGameMaster => _gameMaster == _me;

  /// Whether this person may do more here than look.
  bool get mayTakePart =>
      (channel?.may('send_messages') ?? false) &&
      !(_session.callServer?.onlyReads ?? false);

  bool get mayEndGameMaster =>
      _gameMaster != null &&
      (isGameMaster || (channel?.may('move_members') ?? false));

  bool get mayChangeTurns =>
      mayTakePart && (_gameMaster == null || isGameMaster);

  bool get isMyTurn => _turns.current?.userId == _me;

  /// Whether this person may give the turn to the next one.
  bool get mayGoOn => _turns.turns.isNotEmpty && (mayChangeTurns || isMyTurn);

  /// Whether nobody else sees what this person rolls. Only for the game master.
  bool get hidesRolls => _hidesRolls;
  set hidesRolls(bool hides) {
    _hidesRolls = hides && isGameMaster;
    notifyListeners();
  }

  /// The people in the call who can have a turn, by their id. Dice and turns are not for guests.
  Map<String, String> get people => {
    for (final id in _session.callersInCall.keys)
      if (_session.guestSignOf(id) == null) id: nameOf(id),
  };

  bool isMe(String? userId) => userId == _me;

  bool isHere(String userId) => _session.callersInCall.containsKey(userId);

  /// Of their name. Null while another server is open, which has roles of its own.
  Color? colourOf(String userId) => _session.serverId == _session.callServerId
      ? _session.colourRoleOf(userId)?.color
      : null;

  String nameOf(String userId) =>
      _session.nameOf(userId, serverId: _session.callServerId);

  void _look() {
    final isIn = switch (_session.calls.state.value.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    final hasTable =
        isIn && _session.triesLater && (_session.callServer?.hasDice ?? false);
    final channelId = hasTable ? _session.callChannel?.id : null;
    if (channelId == _channelId) return;
    _channelId = channelId;
    _forget();
    if (channelId != null) unawaited(_load());
    notifyListeners();
  }

  void _forget() {
    _loads++;
    _retry?.cancel();
    _meanwhile = null;
    _gameMaster = null;
    _turns = const TurnList();
    _rolls = [];
    _isLoaded = false;
    _hidesRolls = false;
  }

  Future<void> _load([Duration? wait]) async {
    final channelId = _channelId!;
    final load = ++_loads;
    _retry?.cancel();
    _meanwhile = [];
    final TableDetails there;
    try {
      there = await _session.api.table(channelId);
    } on ApiException {
      // Right after a lost connection the server may not know yet that this device is in the
      // call.
      if (load != _loads || _isDisposed) return;
      final now = wait ?? _retryAfter;
      final next = now * 2;
      _retry = Timer(
        now,
        () => unawaited(_load(next > _longestWait ? _longestWait : next)),
      );
      return;
    }
    if (load != _loads || _isDisposed) return;
    final meanwhile = _meanwhile!;
    _meanwhile = null;
    _isLoaded = true;
    _rolls = [...there.rolls];
    _setTable(there.gameMaster, there.turns);
    for (final news in meanwhile) {
      _apply(news, isNew: false);
    }
    notifyListeners();
  }

  void _hear(LiveTable news) {
    if (news.channelId != _channelId) return;
    _meanwhile?.add(news);
    _apply(news, isNew: true);
    notifyListeners();
  }

  void _apply(LiveTable news, {required bool isNew}) {
    switch (news) {
      case LiveDiceRolled(:final roll):
        _add(roll, isNew: isNew);
      case LiveTableChanged(:final gameMaster, :final turns):
        // Behind the answer to a change that this person made.
        if (turns.revision >= _turns.revision) _setTable(gameMaster, turns);
    }
  }

  void _add(DiceRoll roll, {bool isNew = true}) {
    if (_rolls.any((one) => one.id == roll.id)) return;
    _rolls.add(roll);
    if (_rolls.length > _mostRolls) _rolls.removeAt(0);
    if (isNew) _fell.add(roll);
  }

  void _setTable(String? gameMaster, TurnList turns) {
    final wasMyTurn = isMyTurn;
    final before = _turns;
    _gameMaster = gameMaster;
    _turns = turns;
    if (!isGameMaster) {
      _hidesRolls = false;
      _rolls.removeWhere((roll) => roll.isHidden);
    }
    // Alone on the list, it is one's own turn again.
    if (isMyTurn && (!wasMyTurn || turns.round > before.round)) {
      _myTurns.add(null);
    }
  }

  /// Rolls [dice], such as "2d6+3 climbing". Throws an [ApiException] with the reason if the
  /// server refuses them.
  Future<void> roll(String dice) async {
    final channelId = _channelId;
    if (channelId == null) return;
    final roll = await _session.api.rollDice(
      channelId,
      dice,
      hidden: _hidesRolls,
    );
    if (channelId != _channelId || roll.isHidden && !isGameMaster) return;
    _add(roll);
    notifyListeners();
  }

  Future<void> setGameMaster({required bool on}) async {
    if (_channelId case final channelId?) {
      await _session.api.setGameMaster(channelId, on: on);
    }
  }

  /// Replaces the list of turns with what [change] makes of it. Throws an [ApiException] if
  /// that is refused, also because someone else was faster. Quick changes wait for the ones
  /// before, or they would count as someone else's.
  Future<void> change(TurnList Function(TurnList now) change) {
    final channelId = _channelId;
    final before = _changing;
    Future<void> send() async {
      await before;
      if (channelId != _channelId) return;
      await _sendTurns(
        (channelId) => _session.api.setTurns(channelId, change(_turns)),
      );
    }

    final sent = send();
    // Whoever asked for it hears that it failed.
    _changing = sent.then((_) {}, onError: (_) {});
    return sent;
  }

  Future<void>? _changing;

  /// Gives the turn to the next one. If someone else did so at the same moment, that counts.
  Future<void> next() async {
    try {
      await _sendTurns(
        (channelId) =>
            _session.api.nextTurn(channelId, revision: _turns.revision),
      );
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
    }
  }

  Future<void> _sendTurns(
    Future<TurnList> Function(String channelId) send,
  ) async {
    final channelId = _channelId;
    if (channelId == null) return;
    try {
      final turns = await send(channelId);
      if (channelId != _channelId || turns.revision < _turns.revision) return;
      _setTable(_gameMaster, turns);
      notifyListeners();
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.conflict && channelId == _channelId) {
        unawaited(_load());
      }
      rethrow;
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _retry?.cancel();
    _switches?.removeListener(_look);
    _session
      ..removeListener(_look)
      ..liveStatus.removeListener(notifyListeners);
    _session.calls.state.removeListener(_look);
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    unawaited(_fell.close());
    unawaited(_myTurns.close());
    super.dispose();
  }
}
