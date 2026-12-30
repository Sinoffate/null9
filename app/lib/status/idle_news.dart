import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Where to read that nobody uses this device, and whether others may know.
typedef Idleness = ({
  Listenable changes,
  bool Function() isShared,

  /// How long nobody has used it. Null while the system does not say.
  Future<Duration?> Function() read,
});

/// Tells the server when nobody has used this device for a while, if the person turned
/// that on. The server then shows them as away once all of their devices say so.
///
/// How long it was stays in here. It is not sent, logged or kept, and it is not read at
/// all unless this is on. A system that does not say never counts as idle.
class IdleNews {
  IdleNews(this._from, {required this.isWatching, required this._send}) {
    _from.changes.addListener(_onChange);
    _onChange();
  }

  final Idleness _from;

  /// Whether something plays that the person watches without touching anything.
  final bool Function() isWatching;
  final void Function(Json message) _send;

  static const after = Duration(minutes: 10);

  /// Also how soon others see that the person is back.
  static const every = Duration(seconds: 5);
  static const _whenUnknown = Duration(minutes: 1);

  Timer? _ticks;

  /// Counted here and not with a clock, so that a computer that slept does not come back
  /// as idle.
  Duration _quiet = Duration.zero;
  Duration _nextReading = Duration.zero;

  /// Changes whenever the person did something, so that an older reading is dropped.
  int _turn = 0;
  bool _isReading = false;
  bool _isIdle = false;

  void _onChange() {
    if (_from.isShared()) {
      _ticks ??= Timer.periodic(every, (_) => unawaited(_tick()));
    } else {
      _ticks?.cancel();
      _ticks = null;
      used();
    }
  }

  /// To call when the person talks. The system does not count that.
  void used() {
    _turn++;
    _quiet = _nextReading = Duration.zero;
    _tell(isIdle: false);
  }

  /// To call after every new connection. The server knows nothing about this device then.
  void reconnected() {
    if (_isIdle) _say();
  }

  void _tell({required bool isIdle}) {
    if (isIdle == _isIdle) return;
    _isIdle = isIdle;
    _say();
  }

  void _say() => _send({'type': 'idle', 'idle': _isIdle});

  Future<void> _tick() async {
    if (isWatching()) return used();
    _quiet += every;
    if (_isReading || _quiet < after || _quiet < _nextReading) return;
    final turn = _turn;
    _isReading = true;
    final Duration? idle;
    try {
      idle = await _from.read();
    } finally {
      _isReading = false;
    }
    if (turn != _turn) return;
    final isIdle = idle != null && idle >= after;
    _tell(isIdle: isIdle);
    if (!isIdle) {
      _nextReading = _quiet + (idle == null ? _whenUnknown : after - idle);
    }
  }

  void dispose() {
    _turn++;
    _ticks?.cancel();
    _from.changes.removeListener(_onChange);
  }
}
