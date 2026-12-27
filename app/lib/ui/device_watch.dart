import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';

/// Keeps a list of microphones or speakers up to date while it is on screen.
///
/// It looks again and again, because not every system says when a device comes or goes:
/// Linux never does.
class DeviceWatch {
  DeviceWatch(this._load, this._onChanged) {
    unawaited(_look());
    _timer = Timer.periodic(every, (_) => unawaited(_look()));
  }

  static const every = Duration(seconds: 2);

  final Future<List<AudioDevice>> Function() _load;

  final VoidCallback _onChanged;
  late final Timer _timer;
  var _isLooking = false;

  List<AudioDevice> get devices => _devices;
  List<AudioDevice> _devices = const [];

  Future<void> _look() async {
    if (_isLooking) return;
    _isLooking = true;
    try {
      final found = await _load();
      if (!_timer.isActive || listEquals(found, _devices)) return;
      _devices = found;
      _onChanged();
    } on Exception {
      // The next look tries again.
    } finally {
      _isLooking = false;
    }
  }

  void dispose() => _timer.cancel();
}
