import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';

/// Tells the time by the Null9 server's clock, because this device's can be wrong and can be
/// changed at any moment.
class ServerClock {
  ServerClock(this._ask, {Duration Function()? elapsed})
    : _elapsed = elapsed ?? elapsedHere;

  /// Only goes forward, whatever happens to the clock of the device. It can stand still
  /// while the device sleeps.
  static final _sinceStart = Stopwatch()..start();

  /// A test puts its own time here, because it can't move a stopwatch.
  @visibleForTesting
  static Duration Function() elapsedHere = () => _sinceStart.elapsed;

  static const _tries = 5;

  /// Asks the server for its time, in milliseconds since 1970.
  final Future<int> Function() _ask;
  final Duration Function() _elapsed;

  /// What the server's clock said when [_elapsed] was zero.
  int? _start;
  Future<bool>? _measuring;

  /// In milliseconds since 1970. Null until it was measured.
  int? get now => switch (_start) {
    final start? => start + _elapsed().inMilliseconds,
    null => null,
  };

  /// Asks a few times and believes the answer that came back fastest, because it had the
  /// least time to grow old on its way. Answers whether there was one.
  Future<bool> measure() =>
      _measuring ??= _measure().whenComplete(() => _measuring = null);

  Future<bool> _measure() async {
    Duration? fastest;
    for (var n = 0; n < _tries; n++) {
      final asked = _elapsed();
      final int answer;
      try {
        answer = await _ask();
      } on ApiException {
        break;
      }
      final took = _elapsed() - asked;
      if (fastest != null && took >= fastest) continue;
      fastest = took;
      _start = answer - (asked + took ~/ 2).inMilliseconds;
    }
    return fastest != null;
  }
}
