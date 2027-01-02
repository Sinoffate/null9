import 'package:flutter/foundation.dart';

import 'run.dart';

enum RunPhase {
  ready,
  running,

  /// Every split is done, and the time counts.
  finished,

  /// Ended early, so the time does not count.
  stopped,
}

/// Times one run on the runner's own device. It tells about presses, not about the time
/// going on: whoever shows [elapsed] asks for it with each picture.
class RunTimer extends ChangeNotifier {
  RunTimer(this._run, {required this._keep, Duration Function()? now})
    : _now = now ?? _sinceFirstUse;

  // Not the clock of the device, which someone or the network can set during a run.
  static final _clock = Stopwatch()..start();
  static Duration _sinceFirstUse() => _clock.elapsed;

  /// Keeps the best times on this device.
  final void Function(Run run) _keep;
  final Duration Function() _now;

  Run _run;

  /// [_run] with what was kept of this try.
  late Run _kept = _run;
  RunPhase _phase = RunPhase.ready;
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  final List<Duration> _times = [];

  /// With the best times from before this try.
  Run get run => _run;
  RunPhase get phase => _phase;

  /// When each split was done, counted from the start.
  List<Duration> get times => List.unmodifiable(_times);

  Duration get elapsed => switch (_phase) {
    RunPhase.ready => Duration.zero,
    RunPhase.running => _now() - _start,
    RunPhase.finished || RunPhase.stopped => _end,
  };

  /// Which split the runner is in, or null unless the run is on.
  int? get current => _phase == RunPhase.running ? _times.length : null;

  /// The split that was done last, with the best time for it from before.
  ({Duration time, Duration? best})? get lastSplit => _times.isEmpty
      ? null
      : (time: _times.last, best: _run.bests[_times.length - 1]);

  bool get isNewBest =>
      _phase == RunPhase.finished && _isFaster(_times.length - 1);

  /// Whether the best times of this try are on the device already.
  bool get isKept => _kept != _run;

  /// The splits that were done earlier than ever before.
  List<int> get fasterSplits => [
    for (var i = 0; i < _times.length; i++)
      if (_isFaster(i)) i,
  ];

  bool _isFaster(int split) => switch (_run.bests[split]) {
    null => true,
    final best => _times[split] < best,
  };

  /// One key does both. After the end it does nothing, so that a press too many can't
  /// throw the run away.
  void startOrSplit() {
    switch (_phase) {
      case RunPhase.ready:
        _start = _now();
        _phase = RunPhase.running;
      case RunPhase.running:
        // As exact as what is kept, so that it is the same time everywhere.
        _times.add(Duration(milliseconds: elapsed.inMilliseconds));
        if (_times.length == _run.bests.length) {
          _end = _times.last;
          _phase = RunPhase.finished;
          _keepTimes();
        }
      case RunPhase.finished || RunPhase.stopped:
        return;
    }
    notifyListeners();
  }

  /// Takes back the last split, or the stop. The time went on meanwhile.
  void undo() {
    switch (_phase) {
      case RunPhase.running || RunPhase.finished when _times.isNotEmpty:
        _times.removeLast();
      case RunPhase.stopped:
        break;
      case _:
        return;
    }
    _phase = RunPhase.running;
    if (_kept != _run) _keep(_kept = _run);
    notifyListeners();
  }

  /// Ends the run early. A plain stopwatch has no other end, so there the time counts.
  void stop() {
    if (_phase != RunPhase.running) return;
    if (_run.splits.isEmpty) return startOrSplit();
    _end = elapsed;
    _phase = RunPhase.stopped;
    notifyListeners();
  }

  /// Keeps the [fasterSplits] of a run that ended early.
  void keepBestSplits() {
    if (_phase != RunPhase.stopped) return;
    _keepTimes();
    notifyListeners();
  }

  void _keepTimes() {
    final better = _run.withTimes(_times);
    if (better != _run) _keep(_kept = better);
  }

  /// Back to zero, for another try.
  void again() {
    _run = _kept;
    _times.clear();
    _phase = RunPhase.ready;
    notifyListeners();
  }
}
