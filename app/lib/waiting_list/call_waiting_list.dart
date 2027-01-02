import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../state/session.dart';
import 'followed_list.dart';
import 'models.dart';
import 'waiting_list_api.dart';

/// This person has just come in, and has not said yet whether they play.
class OwnTurn {
  const OwnTurn._(this.channelId, this.channel, this.wentOut, this.seats);

  final String channelId;
  final String channel;

  /// The names of those who made way. Empty where that is not known.
  final List<String> wentOut;
  final int seats;

  /// "Tess went out." Empty where that is not known.
  String get whoWentOut =>
      wentOut.isEmpty ? '' : '${namesInWords(wentOut)} went out.';
}

/// What just happened on the list, in words.
typedef WaitingNote = ({
  String text,

  /// The step that it was. Null if it was none.
  String? step,
});

/// The waiting list of the call that this device is in.
///
/// It only says who plays. Nobody is moved, unmuted or put into a game by it.
class CallWaitingList extends ChangeNotifier {
  CallWaitingList(this._session) {
    _session
      ..addListener(_look)
      ..callState.addListener(_look)
      ..liveStatus.addListener(_notify);
  }

  /// How long a note about the last step stays.
  static const noteTime = Duration(seconds: 10);

  final Session _session;
  FollowedList? _followed;
  bool _isDisposed = false;

  /// Who started the list, if this device was there.
  String? _startedBy;

  /// Whether this person doesn't want to be asked about this list.
  bool _isDeclined = false;
  Timer? _noteEnd;

  String get _me => _session.account.id;

  /// Whether this call can have a list. Teams of a split call have none: the list stays with
  /// the channel that was split.
  bool get isOffered => _followed != null;

  /// Whether the server has said what there is.
  bool get isLoaded => _followed?.isLoaded ?? false;
  bool get isConnected => _session.liveStatus.value.isConnected;

  /// Null if the call has none.
  WaitingList? get list => _followed?.list;

  bool get isOnList => list?.has(_me) ?? false;
  bool get isPlaying => list?.player(_me) != null;
  bool get isNext => list?.next.contains(_me) ?? false;
  bool get isSittingOut => list?.waiter(_me)?.sitsOut ?? false;

  /// This person's place among those who wait, from 1. Null if they don't wait.
  int? get ownPlace {
    final at = list?.waiting.indexWhere((one) => one.userId == _me) ?? -1;
    return at < 0 ? null : at + 1;
  }

  /// Whether this person may do more here than read. "Not now" and leaving need nothing.
  bool get mayTakePart =>
      (_session.callChannel?.may('send_messages') ?? false) &&
      _session.callServer?.timedOutUntil == null;

  bool get mayEnd =>
      isOnList || (_session.callChannel?.may('move_members') ?? false);
  bool get mayTakeBack =>
      isOnList && mayTakePart && (list?.canTakeBack ?? false);

  /// Until this person has answered.
  OwnTurn? get turn => _turn;
  OwnTurn? _turn;

  /// Whether to ask this person if they want to be on the list.
  bool get isAsking =>
      list != null && !isOnList && mayTakePart && !_isDeclined && isConnected;

  /// "Ann started a waiting list", as far as this device knows.
  String get question => switch (_startedBy) {
    final by? => '${nameOf(by)} started a waiting list',
    null => 'This call has a waiting list',
  };

  /// Whether what the [note] says can be taken back by this person.
  bool get mayTakeNoteBack =>
      _note?.step != null && _note!.step == list?.step && mayTakeBack;

  WaitingNote? get note => _note;
  WaitingNote? _note;

  /// When this device heard of the last step. Null if that was before it joined.
  DateTime? get lastStepAt => _heard?.step == list?.step ? _heard?.at : null;
  ({String step, DateTime at})? _heard;

  /// Who was in the call at the last look.
  Set<String> _here = const {};

  bool isHere(String userId) => _session.callersInCall.containsKey(userId);

  /// "You" for this person.
  String nameOf(String userId) => userId == _me
      ? 'You'
      : _session.nameOf(userId, serverId: _session.callServerId);

  /// This person first.
  List<String> namesOf(Iterable<String> ids) => [
    if (ids.contains(_me)) 'You',
    for (final id in ids)
      if (id != _me) nameOf(id),
  ];

  /// "Ben plays", "You play" or "You and Vee play".
  String say(Iterable<String> ids, String one, String more) {
    final names = namesOf(ids);
    return '${namesInWords(names)} '
        '${names.length == 1 && names.single != 'You' ? one : more}';
  }

  /// Who could come in for [userId], who plays. Null if this person may not do that, or if
  /// that one said that they are in.
  String? insteadOf(Player player) {
    final next = list?.next.firstOrNull;
    return isPlaying &&
            mayTakePart &&
            player.userId != _me &&
            (!player.hasAnswered || !isHere(player.userId))
        ? next
        : null;
  }

  void _look() {
    if (_isDisposed) return;
    final isIn = switch (_session.callState.value.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    final channel = _session.callChannel;
    final isOn =
        isIn &&
        _session.triesLater &&
        !_session.isGuest &&
        channel?.temporary?.splitFrom == null &&
        (_session.callServer?.hasWaitingList ?? false);
    final channelId = isOn ? channel?.id : null;
    if (channelId == _followed?.channelId) {
      final here = _session.callersInCall.keys.toSet();
      if (setEquals(here, _here)) return;
      _here = here;
      if (list != null) _notify();
      return;
    }
    _followed?.dispose();
    _forget();
    _followed = channelId == null
        ? null
        : (FollowedList(_session, channelId, onNews: _onNews)
            ..addListener(_onList));
    _notify();
  }

  void _forget() {
    _startedBy = null;
    _isDeclined = false;
    _turn = null;
    _heard = null;
    _clearNote();
  }

  void _onList() {
    final now = list;
    if (now == null) {
      _forget();
    } else if (now.player(_me)?.hasAnswered ?? true) {
      _turn = null;
    } else {
      _turn ??= OwnTurn._(
        _followed!.channelId,
        _session.callChannel?.name ?? '',
        const [],
        now.seats,
      );
    }
    _notify();
  }

  void _onNews(WaitingList? before, WaitingList? now) {
    if (now == null) return;
    if (before == null) {
      _startedBy = now.playing.length == 1 && now.waiting.isEmpty
          ? now.playing.single.userId
          : null;
      return;
    }
    final came = [
      for (final one in now.playing)
        if (before.player(one.userId) == null) one.userId,
    ];
    final went = [
      for (final one in before.playing)
        if (now.player(one.userId) == null) one.userId,
    ];
    if (came.contains(_me) && !now.player(_me)!.hasAnswered) {
      _turn = OwnTurn._(
        _followed!.channelId,
        _session.callChannel?.name ?? '',
        namesOf(went),
        now.seats,
      );
    }
    final isStep = before.step != now.step;
    if (isStep) _heard = (step: now.step, at: DateTime.now());
    final text = _inWords(now, came, went, isStep: isStep);
    if (text == null) return;
    _say(text, step: isStep ? now.step : null);
  }

  String? _inWords(
    WaitingList now,
    List<String> came,
    List<String> went, {
    required bool isStep,
  }) {
    final plays = came.isEmpty ? '' : ' ${say(came, 'plays', 'play')}.';
    final sitOut = [
      for (final id in went)
        if (now.waiter(id)?.sitsOut ?? false) id,
    ];
    final last = isStep ? now.lastStep : null;
    if (last != null && last.kind != StepKind.replaced) {
      final by = nameOf(last.userId);
      return switch (last.kind) {
        StepKind.roundOver when came.isEmpty && went.isEmpty =>
          '$by ended the round. Nobody changes.',
        StepKind.roundOver when went.isEmpty => '$by ended the round.$plays',
        StepKind.roundOver =>
          '$by ended the round. ${say(came, 'plays', 'play')}, and '
              '${say(went, 'waits', 'wait')}.',
        StepKind.changed =>
          '$by changed the numbers: ${now.seats} can play, and '
              '${now.change} ${now.change == 1 ? 'changes' : 'change'} after a round.',
        StepKind.takenBack => '$by took the last step back.',
        StepKind.replaced || StepKind.other => null,
      };
    }
    if (sitOut.isNotEmpty) {
      return '${say(sitOut, 'sits out', 'sit out')}.$plays';
    }
    return went.isEmpty || came.isEmpty
        ? null
        : '${say(went, 'is off the list', 'are off the list')}.$plays';
  }

  void _say(String text, {String? step}) {
    _noteEnd?.cancel();
    _note = (text: text, step: step);
    _noteEnd = Timer(noteTime, () {
      _clearNote();
      _notify();
    });
    _notify();
  }

  void _clearNote() {
    _noteEnd?.cancel();
    _note = null;
  }

  void decline() {
    _isDeclined = true;
    _notify();
  }

  /// Each of these throws an [ApiException] if it did not work out.
  Future<void> start({required int seats, required int change}) async {
    if (_followed case final followed?) {
      await _api.start(followed.channelId, seats: seats, change: change);
      // The news about it can be late, or lost with the connection.
      await _loadAgain(followed);
    }
  }

  Future<void> resize({required int seats, required int change}) => _press(
    (channelId, step) =>
        _api.resize(channelId, step: step, seats: seats, change: change),
  );

  /// Whether it counted. Not if someone else was faster, and then the [note] says so.
  Future<bool> endRound() =>
      _press((channelId, step) => _api.endRound(channelId, step: step));

  Future<void> takeBack() =>
      _press((channelId, step) => _api.takeBack(channelId, step: step));

  Future<void> replace(String userId) =>
      _press((channelId, step) => _api.replace(channelId, userId, step: step));

  Future<void> join() => _do(_api.join);

  Future<void> leave() async {
    await _do(_api.leave);
    _isDeclined = true;
    _notify();
  }

  Future<void> end() => _do(_api.end);

  /// Answers the question whether this person plays, or sits out until they are back.
  Future<void> answer({required bool isIn}) =>
      _do((id) => isIn ? _api.sayIn(id) : _api.sitOut(id, on: true));

  Future<void> comeBack() => _do((id) => _api.sitOut(id, on: false));

  WaitingListApi get _api => _session.api.waitingLists;

  Future<void> _do(Future<void> Function(String channelId) what) async {
    final followed = _followed;
    if (followed == null) return;
    await what(followed.channelId);
    await _loadAgain(followed);
  }

  /// Does what counts only once for two people who press at the same moment. Whether it did.
  Future<bool> _press(
    Future<void> Function(String channelId, String step) what,
  ) async {
    final followed = _followed;
    final step = list?.step;
    if (followed == null || step == null) return false;
    try {
      await what(followed.channelId, step);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
      await followed.load();
      if (followed != _followed || list?.step == step) rethrow;
      final now = list;
      final last = now?.lastStep;
      if (now == null || last == null) return false;
      if (lastStepAt == null) _heard = (step: now.step, at: DateTime.now());
      final by = nameOf(last.userId);
      _say(switch (last.kind) {
        StepKind.roundOver => '$by ended the round already.',
        StepKind.takenBack => '$by took the last step back already.',
        _ => '$by was faster. Look at the list again.',
      });
      return false;
    }
    await _loadAgain(followed);
    return true;
  }

  Future<void> _loadAgain(FollowedList followed) async {
    // With a connection, the news about it comes by itself.
    if (!isConnected && followed == _followed) await followed.load();
  }

  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session
      ..removeListener(_look)
      ..callState.removeListener(_look)
      ..liveStatus.removeListener(_notify);
    _noteEnd?.cancel();
    _followed?.dispose();
    super.dispose();
  }
}
