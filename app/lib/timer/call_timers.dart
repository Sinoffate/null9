import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../state/session.dart';
import 'call_timer.dart';
import 'server_clock.dart';

/// Something to tell the person about the timer of their call.
enum TimerNews {
  started,
  tenSecondsLeft,
  roundOver,
  pauseOver,
  timeUp,
  stopped,
}

/// The timer of the call that this device is in. The server says when it began, and this
/// counts down. It notifies when there is something else to show than another second.
class CallTimers extends ChangeNotifier {
  CallTimers(this._session, {Duration Function()? elapsed})
    : _clock = ServerClock(_session.api.serverTime, elapsed: elapsed) {
    _session.addListener(refresh);
    _session.liveStatus.addListener(_onLive);
  }

  /// How long "Time is up" stays.
  static const _shownAfterEnd = Duration(minutes: 1);

  /// Anything older is not worth a sound any more, for example after the device slept.
  static const _fresh = Duration(seconds: 3);
  static const _soonOver = 10;

  /// How long to wait after the server didn't tell its time. It doubles each time.
  static const _firstWait = Duration(seconds: 5);
  static const _longestWait = Duration(minutes: 2);

  final Session _session;
  final ServerClock _clock;
  final _news = StreamController<TimerNews>.broadcast(sync: true);
  final _moment = ValueNotifier<TimerMoment?>(null);

  CallTimer? _timer;

  /// The one that the person put away after its end, or stopped.
  CallTimer? _closed;
  Timer? _next;

  /// Asks for the server's time again after a failure.
  Timer? _again;
  Duration _wait = _firstWait;
  bool _isAsking = false;

  /// Whether what the clock knows can be believed. Not after a sleep or a lost connection.
  bool _isClockRight = false;
  late bool _wasConnected = isConnected;

  /// The time of this device when the last second was counted, to notice that it slept.
  DateTime? _countedAt;
  bool _isDisposed = false;

  /// What to say or play now. A timer that was running already when this person came is none.
  Stream<TimerNews> get news => _news.stream;

  /// Where the timer is, once a second.
  ValueListenable<TimerMoment?> get moment => _moment;

  /// The timer to show, also for a moment after it ended or someone stopped it.
  CallTimer? get timer => _moment.value == null ? null : _timer;

  bool get isRunning =>
      timer != null &&
      !timer!.isStopped &&
      _moment.value!.phase != TimerPhase.over;

  /// Whether the server and this version of the app have timers at all.
  bool get isOffered => _session.triesLater && _session.callHasTimer;

  /// Why nobody can start one now. Null if someone can.
  String? get whyNotStart => !isRunning
      ? null
      : isMine
      ? 'Your timer is still running'
      : "$starter's timer is still running";

  /// Whether the server can still say that something changed.
  bool get isConnected => _session.liveStatus.value.isConnected;

  bool get isMine => timer?.by == _session.account.id;

  /// Whether the call is split into teams, which all have the same timer.
  bool get isForTeams => switch (_session.callChannel) {
    final channel? => _session.teams.around(channel) != null,
    null => false,
  };

  bool get mayStop =>
      isRunning &&
      (isMine || (_session.callChannel?.may('move_members') ?? false));

  /// The name of the person who started it.
  String get starter => _nameOf(_timer?.by);

  /// The name of the person who stopped it.
  String get stopper => _nameOf(_timer?.stoppedBy);

  String _nameOf(String? id) => id == null
      ? 'Someone'
      : id == _session.account.id
      ? 'You'
      : _session.nameOf(id, serverId: _session.callServerId);

  /// When all of it ends or ended, by the clock of this device.
  DateTime? get endsAt {
    final now = _clock.now;
    if (timer == null || now == null) return null;
    final end = _timer!.startedAt + _timer!.plan.length.inMilliseconds;
    return DateTime.now().add(Duration(milliseconds: end - now));
  }

  /// Answers with what went wrong, if anything did.
  Future<String?> start(TimerPlan plan) =>
      _change((channelId) => _session.api.startTimer(channelId, plan));

  Future<String?> stop() => _change(_session.api.stopTimer);

  Future<String?> _change(Future<void> Function(String channelId) how) async {
    final channelId = _session.callChannel?.id;
    if (channelId == null) return 'You are not in a call any more.';
    try {
      await how(channelId);
      return null;
    } on ApiException catch (error) {
      return error.message;
    }
  }

  /// Puts away a timer that is over.
  void close() {
    _closed = _timer;
    refresh();
  }

  /// The timer that the server told of, if it is one to show.
  CallTimer? get _told {
    final told = _session.triesLater ? _session.timerInCall : null;
    if (told == null || told.isSameAs(_closed)) return null;
    final isStoppedHere =
        told.isStopped && told.stoppedBy == _session.account.id;
    return isStoppedHere ? null : told;
  }

  /// Looks again at what the server said last, and at whether timers are shown at all.
  void refresh() {
    if (_isDisposed) return;
    final told = _told;
    if (told == null) {
      _forgetFailures();
      return _show(null);
    }
    if (told == _timer && _moment.value != null) return;
    if (!_isClockRight) _measure();
    if (_clock.now != null) _show(told);
  }

  void _forgetFailures() {
    _again?.cancel();
    _wait = _firstWait;
  }

  /// Does nothing while it asks already, or waits after a failure.
  void _measure() {
    if (_isAsking || (_again?.isActive ?? false)) return;
    _isAsking = true;
    unawaited(
      _clock.measure().then((worked) {
        _isAsking = false;
        if (_isDisposed) return;
        if (worked) {
          _isClockRight = true;
          _wait = _firstWait;
          return _moment.value == null ? refresh() : _count();
        }
        // Without a timer there is nothing to ask for. The next one asks.
        if (_told == null) return;
        _again = Timer(_wait, _measure);
        final next = _wait * 2;
        _wait = next > _longestWait ? _longestWait : next;
      }),
    );
  }

  /// This device may have slept, and its clock with it.
  void _onLive() {
    final isBack = isConnected && !_wasConnected;
    _wasConnected = isConnected;
    if (isBack) {
      _isClockRight = false;
      _forgetFailures();
      if (_told != null) _measure();
    }
    notifyListeners();
  }

  void _show(CallTimer? timer) {
    final before = _timer;
    final wasShown = _moment.value != null;
    if (timer == null && !wasShown) {
      _timer = null;
      return;
    }
    _next?.cancel();
    _timer = timer;
    if (timer == null) {
      _moment.value = null;
      return notifyListeners();
    }
    if (timer.isStopped) {
      _moment.value = timer.at(_clock.now!);
      notifyListeners();
      if (wasShown && timer.isSameAs(before)) _news.add(TimerNews.stopped);
      return;
    }
    final isNew = !timer.isSameAs(before) || !wasShown;
    if (isNew) _moment.value = null;
    _count();
    if (isNew && (_moment.value?.phase == TimerPhase.round)) {
      final gone = _clock.now! - timer.startedAt;
      if (gone < _fresh.inMilliseconds && !isMine) _news.add(TimerNews.started);
    }
  }

  /// Shows the second that it is now, and wakes up for the next one.
  void _count() {
    _next?.cancel();
    final timer = _timer;
    if (timer == null || timer.isStopped || _isDisposed) return;
    _noticeSleep();
    final before = _moment.value;
    final now = timer.at(_clock.now!);
    if (now.phase == TimerPhase.over && now.since >= _shownAfterEnd) {
      return _show(null);
    }
    _moment.value = now;
    if (before?.phase != now.phase || before?.number != now.number) {
      notifyListeners();
    }
    if (before != null) _tell(before, now);
    final untilNext = now.phase == TimerPhase.over
        ? _shownAfterEnd - now.since
        : Duration(milliseconds: (now.left.inMilliseconds - 1) % 1000 + 1);
    _next = Timer(untilNext, _count);
  }

  void _tell(TimerMoment before, TimerMoment now) {
    if (before.phase == now.phase && before.number == now.number) {
      if (before.seconds > _soonOver &&
          now.seconds <= _soonOver &&
          now.phase == TimerPhase.round) {
        _news.add(TimerNews.tenSecondsLeft);
      }
      return;
    }
    // It can also go back a little, when the clock is measured again.
    final isLater =
        now.phase == TimerPhase.over ||
        now.number > before.number ||
        now.number == before.number && now.phase == TimerPhase.pause;
    if (!isLater || before.phase == TimerPhase.over || now.since > _fresh) {
      return;
    }
    _news.add(switch (now.phase) {
      TimerPhase.over => TimerNews.timeUp,
      TimerPhase.pause => TimerNews.roundOver,
      TimerPhase.round when before.phase == TimerPhase.pause =>
        TimerNews.pauseOver,
      TimerPhase.round => TimerNews.roundOver,
    });
  }

  /// While a device sleeps, the clock that this counts by can stand still.
  void _noticeSleep() {
    final now = DateTime.now();
    final before = _countedAt;
    _countedAt = now;
    if (before == null || _moment.value == null) return;
    if (now.difference(before).abs() > const Duration(seconds: 5)) {
      _isClockRight = false;
      _measure();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _next?.cancel();
    _again?.cancel();
    _session.removeListener(refresh);
    _session.liveStatus.removeListener(_onLive);
    unawaited(_news.close());
    _moment.dispose();
    super.dispose();
  }
}
