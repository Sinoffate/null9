import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../state/session.dart';

/// Asks someone who has been away from a call for a while whether they are still there, and
/// then moves this device to the server's away channel.
///
/// Away means that they did not talk, and that nobody used the computer. Whoever plays
/// without talking is not away. How long the computer was idle stays in here: it is not
/// sent, logged or kept, and it is read only once they have been quiet for long enough.
class AwayWatch extends ChangeNotifier {
  AwayWatch({
    required this.session,
    required this.idleTime,
    this.askStillThere,
  }) {
    session.addListener(_onChange);
    session.calls.state.addListener(_onChange);
    session.calls.streaming.state.addListener(_onChange);
    _onChange();
  }

  final Session session;

  /// Answers null while the system does not say. That never counts as away.
  final Future<Duration?> Function() idleTime;

  /// Plays the sound that goes with the question.
  final void Function()? askStillThere;

  /// How long the question stays before the move.
  static const notice = Duration(seconds: 60);
  static const _whenUnknown = Duration(minutes: 1);

  /// How long until the move, while the question is open. Null otherwise.
  int? get secondsLeft => _secondsLeft;
  int? _secondsLeft;

  /// Where to, and after how many minutes.
  ({Channel to, int minutes})? get plan => session.awayPlan;

  /// Whether speaking is an answer. Nobody hears someone who is muted.
  bool get maySpeak {
    final state = session.calls.state.value;
    return state.maySpeak &&
        !state.isMuted &&
        !(session.callChannel?.isMutedHere ?? false);
  }

  Timer? _ticks;
  String? _callId;

  /// Counted here and not with a clock, so that a computer that slept does not come back
  /// to a move.
  int _quietSeconds = 0;
  int _nextReading = 0;

  /// Changes whenever the person did something, so that an older reading is dropped.
  int _turn = 0;
  bool _isReading = false;
  bool _isDisposed = false;

  void _onChange() {
    final state = session.calls.state.value;
    final isInCall = switch (state.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    final callId = isInCall ? session.callChannel?.id : null;
    final isTalking = state.people.any((one) => one.isMe && one.isTalking);
    final applies = callId != null && plan != null;
    if (callId != _callId || isTalking || !applies) iAmHere();
    _callId = callId;
    if (!applies) {
      _ticks?.cancel();
      _ticks = null;
    } else {
      _ticks ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_tick()),
      );
    }
  }

  /// Starts counting anew, and closes the question.
  void iAmHere() {
    _turn++;
    _quietSeconds = _nextReading = 0;
    _ask(null);
  }

  void _ask(int? secondsLeft) {
    if (_isDisposed || secondsLeft == _secondsLeft) return;
    _secondsLeft = secondsLeft;
    notifyListeners();
  }

  Future<void> _tick() async {
    final plan = this.plan;
    if (plan == null) return iAmHere();
    _quietSeconds++;
    final askAfter = Duration(minutes: plan.minutes) - notice;
    if (_isReading ||
        _quietSeconds < askAfter.inSeconds ||
        _quietSeconds < _nextReading) {
      return;
    }
    final turn = _turn;
    _isReading = true;
    final Duration? idle;
    try {
      idle = await idleTime();
    } finally {
      _isReading = false;
    }
    if (_isDisposed || turn != _turn) return;
    if (idle == null || idle < askAfter) {
      _ask(null);
      final wait = idle == null ? _whenUnknown : askAfter - idle;
      _nextReading = _quietSeconds + wait.inSeconds;
      return;
    }
    final left = _secondsLeft;
    if (left == null) {
      _ask(notice.inSeconds);
      askStillThere?.call();
    } else if (left > 1) {
      _ask(left - 1);
    } else {
      iAmHere();
      await session.moveAway();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _ticks?.cancel();
    session.removeListener(_onChange);
    session.calls.state.removeListener(_onChange);
    session.calls.streaming.state.removeListener(_onChange);
    super.dispose();
  }
}
