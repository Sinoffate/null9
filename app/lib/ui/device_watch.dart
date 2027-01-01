import 'dart:async';

import 'package:flutter/foundation.dart';

/// Keeps a list of microphones, speakers or cameras up to date while it is on screen.
///
/// It looks again and again, because not every system says when a device comes or goes:
/// Linux never does.
class DeviceWatch<T> {
  DeviceWatch(this._load, this._onChanged, {this._onLook}) {
    unawaited(_look());
    _timer = Timer.periodic(every, (_) => unawaited(_look()));
  }

  static const every = Duration(seconds: 2);

  final Future<List<T>> Function() _load;

  final VoidCallback _onChanged;

  /// Runs after each look, whether anything changed or not.
  final VoidCallback? _onLook;
  late final Timer _timer;
  var _isLooking = false;

  List<T> get devices => _devices;
  List<T> _devices = const [];

  Future<void> _look() async {
    if (_isLooking) return;
    _isLooking = true;
    try {
      final found = await _load();
      if (!_timer.isActive) return;
      if (!listEquals(found, _devices)) {
        _devices = found;
        _onChanged();
      }
      _onLook?.call();
    } on Exception {
      // The next look tries again.
    } finally {
      _isLooking = false;
    }
  }

  void dispose() => _timer.cancel();
}
