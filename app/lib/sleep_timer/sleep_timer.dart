import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../state/session.dart';
import '../state/settings.dart';

enum SleepKind { after, at, quiet }

/// When to leave the call.
@immutable
class SleepPlan {
  /// In so many [minutes].
  const SleepPlan.after(this.minutes) : kind = SleepKind.after;

  /// At a time of the day, in [minutes] since midnight.
  const SleepPlan.at(this.minutes) : kind = SleepKind.at;

  /// Once the person has not said a word for so many [minutes].
  const SleepPlan.quiet(this.minutes) : kind = SleepKind.quiet;

  const SleepPlan._(this.kind, this.minutes);

  static const _aDay = 24 * 60;

  /// Null for anything that [toString] did not write.
  static SleepPlan? parse(String text) {
    final [name, ...rest] = text.split(' ');
    final kind = SleepKind.values.asNameMap()[name];
    final minutes = rest.length == 1 ? int.tryParse(rest.single) : null;
    if (kind == null || minutes == null) return null;
    final least = kind == SleepKind.at ? 0 : 1;
    if (minutes < least || minutes >= _aDay) return null;
    return SleepPlan._(kind, minutes);
  }

  final SleepKind kind;
  final int minutes;

  /// When this ends, if it is set [now] and nobody says a word.
  DateTime endFrom(DateTime now) {
    if (kind != SleepKind.at) return now.add(Duration(minutes: minutes));
    DateTime on(int day) =>
        DateTime(now.year, now.month, day, minutes ~/ 60, minutes % 60);
    final today = on(now.day);
    return today.isAfter(now) ? today : on(now.day + 1);
  }

  @override
  bool operator ==(Object other) =>
      other is SleepPlan && other.kind == kind && other.minutes == minutes;
  @override
  int get hashCode => Object.hash(kind, minutes);
  @override
  String toString() => '${kind.name} $minutes';
}

/// Something about the timer to say for a moment.
enum SleepNote {
  /// The person stayed, and a set time is off.
  stayed,

  /// They are in another call, for which it was not set.
  off,
}

/// The call that the timer left.
typedef SleptCall = ({
  Channel channel,
  DateTime at,

  /// Whether the device slept past the end.
  bool whileAsleep,
});

/// Leaves the call at a set time, or once the person has been quiet for a while.
///
/// All of it stays on this device. A word counts only if it was sent to the call, so this
/// never listens to a closed microphone, and someone who is muted is quiet.
class SleepTimer extends ChangeNotifier {
  SleepTimer(
    this._session,
    this._settings, {
    this.clock = DateTime.now,
    this._keepAwake,
  }) {
    _session.addListener(_onChange);
    _calls.state.addListener(_onChange);
    _onChange();
  }

  final Session _session;
  final Settings _settings;
  final DateTime Function() clock;

  /// Keeps a phone from sleeping, at most this long. Null on a computer.
  final void Function(Duration time)? _keepAwake;

  CallService get _calls => _session.calls;

  /// How long the sign stays before the person leaves.
  static const notice = Duration(minutes: 1);
  static const _tick = Duration(seconds: 1);

  /// Longer between two ticks means that the device slept.
  static const _aSleep = Duration(seconds: 15);
  static const _awakeAgainAfter = Duration(minutes: 1);
  static const _awakeFor = Duration(seconds: 90);
  static const _showsStayed = Duration(seconds: 10);

  /// For this long after a call, the next one offers to set the timer again.
  static const _showsOff = Duration(minutes: 1);

  static const _last = 'sleep_timer.last';

  /// What the person used last.
  SleepPlan get last =>
      SleepPlan.parse(_settings.choice<String>(_last) ?? '') ??
      const SleepPlan.after(60);

  /// Null while the timer is off.
  SleepPlan? get plan => _plan;
  SleepPlan? _plan;

  /// When the person leaves. While waiting for quiet, a word moves it.
  DateTime? get endsAt => _endsAt;
  DateTime? _endsAt;

  /// How long until then at the earliest, rounded up. Only while waiting for quiet.
  int? get minutesLeft => _minutesLeft;
  int? _minutesLeft;

  /// The same in the last minute, and null before it.
  int? get secondsLeft => _secondsLeft;
  int? _secondsLeft;

  SleepNote? get note => _note;
  SleepNote? _note;
  Timer? _noteEnds;

  /// Until the person closes this or joins a call.
  SleptCall? get left => _left;
  SleptCall? _left;

  /// Whether this ends something that the person shares too.
  bool get endsOwnShare =>
      _calls.state.value.shares.any((share) => share.isMine) ||
      _calls.streaming.state.value.isOn;

  bool get _isTalking =>
      _calls.state.value.people.any((one) => one.isMe && one.isTalking) ||
      _calls.state.value.whispers.isHeard;

  String? _callId;
  Timer? _ticks;
  late DateTime _tickedAt;
  late DateTime _awakeSince;

  /// The timer that ended with its call.
  ({SleepPlan plan, DateTime endsAt, DateTime since})? _ended;

  void _onChange() {
    final callId = _session.callChannel?.id;
    if (callId != _callId) {
      _callId = callId;
      _onOtherCall();
    } else if (_plan == null) {
      return;
    } else if (!_endsAt!.isAfter(clock())) {
      // Woke up, and did not get to count yet.
      _onTick();
    } else if (_isTalking) {
      _heard();
    }
  }

  void _onOtherCall() {
    final now = clock();
    if (_plan case final plan?) {
      _ended = (plan: plan, endsAt: _endsAt!, since: now);
      _stop();
    }
    if (_callId != null) {
      _left = null;
      final ended = _ended;
      if (ended != null && now.difference(ended.since) < _showsOff) {
        _say(SleepNote.off, _showsOff);
      } else {
        _ended = null;
      }
    } else {
      _say(null);
    }
    notifyListeners();
  }

  /// Does nothing outside a call.
  void set(SleepPlan plan) {
    _settings.setChoice(_last, '$plan');
    _start(plan, plan.endFrom(clock()));
  }

  /// Sets the timer from the call before, to the same time.
  void setAgain() {
    final ended = _ended;
    if (ended == null) return;
    final now = clock();
    final isOver = !ended.endsAt.isAfter(now);
    _start(
      ended.plan,
      isOver || ended.plan.kind == SleepKind.quiet
          ? ended.plan.endFrom(now)
          : ended.endsAt,
    );
  }

  void _start(SleepPlan plan, DateTime endsAt) {
    if (_callId == null) return;
    _ended = null;
    _say(null);
    _plan = plan;
    _endsAt = endsAt;
    _tickedAt = _awakeSince = clock();
    _keepAwake?.call(_awakeFor);
    _ticks ??= Timer.periodic(_tick, (_) => _onTick());
    _count();
    notifyListeners();
  }

  void turnOff() {
    _stop();
    notifyListeners();
  }

  void _stop() {
    _ticks?.cancel();
    _ticks = null;
    _plan = _endsAt = _minutesLeft = _secondsLeft = null;
  }

  /// Turns a set time off, and starts waiting for quiet anew.
  void stay() {
    final plan = _plan;
    if (plan == null) return;
    if (plan.kind == SleepKind.quiet) {
      _endsAt = plan.endFrom(clock());
      if (_count()) notifyListeners();
    } else {
      _stop();
      _say(SleepNote.stayed, _showsStayed);
      notifyListeners();
    }
  }

  /// A word before the last minute doesn't change a set time.
  void _heard() {
    if (_plan?.kind == SleepKind.quiet || _secondsLeft != null) stay();
  }

  void _onTick() {
    final now = clock();
    final hasSlept = now.difference(_tickedAt) > _aSleep;
    _tickedAt = now;
    // The state says nothing new while someone goes on talking.
    if (!hasSlept && _isTalking) _heard();
    if (_plan == null) return;
    if (!_endsAt!.isAfter(now)) {
      unawaited(_leave(whileAsleep: hasSlept));
      return;
    }
    if (now.difference(_awakeSince) >= _awakeAgainAfter) {
      _awakeSince = now;
      _keepAwake?.call(_awakeFor);
    }
    if (_count()) notifyListeners();
  }

  /// Answers whether the screens have something new to show.
  bool _count() {
    final time = _endsAt!.difference(clock());
    int up(Duration unit) => (time.inMicroseconds / unit.inMicroseconds).ceil();
    final minutes = _plan!.kind == SleepKind.quiet
        ? up(const Duration(minutes: 1))
        : null;
    final seconds = time <= notice ? up(const Duration(seconds: 1)) : null;
    if ((minutes, seconds) == (_minutesLeft, _secondsLeft)) return false;
    _minutesLeft = minutes;
    _secondsLeft = seconds;
    return true;
  }

  void _say(SleepNote? note, [Duration? time]) {
    _noteEnds?.cancel();
    _noteEnds = null;
    _note = note;
    if (note == null) return;
    _noteEnds = Timer(time!, () {
      _note = _ended = null;
      notifyListeners();
    });
  }

  void leaveNow() {
    if (_plan != null) unawaited(_leave(whileAsleep: false));
  }

  Future<void> _leave({required bool whileAsleep}) async {
    final channel = _session.callChannel;
    _stop();
    if (channel == null) return notifyListeners();
    // The call first: whatever goes wrong with the rest, nobody hears them any more.
    final leaving = _session.leaveCall();
    _left = (channel: channel, at: clock(), whileAsleep: whileAsleep);
    notifyListeners();
    for (final share in [..._calls.watching.state.value.watched]) {
      _calls.watching.close(share);
    }
    await Future.wait([
      _end(leaving),
      if (_calls.streaming.state.value.isOn) _end(_calls.streaming.stop()),
    ]);
  }

  static Future<void> _end(Future<void> ending) async {
    try {
      await ending;
    } on CallException {
      // There is nobody to tell, and the panel about a stream stays if it goes on.
    }
  }

  void dismissLeft() {
    _left = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _stop();
    _noteEnds?.cancel();
    _session.removeListener(_onChange);
    _calls.state.removeListener(_onChange);
    super.dispose();
  }
}
