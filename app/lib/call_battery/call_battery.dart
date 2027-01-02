import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import 'battery_system.dart';
import 'battery_use.dart';

/// Knows what the phone's battery lost in the call, and in the last call until the next one
/// begins. It looks when a call begins and ends, when a charger comes or goes, and when it is
/// asked to [look], so that it costs the battery nothing itself.
class CallBattery extends ChangeNotifier {
  CallBattery({
    required this._calls,
    required this._system,
    required this._settings,
    required this._channelOf,
  }) {
    _system.onPlug = _add;
    _calls.addListener(_follow);
    _settings.addListener(_follow);
    _follow();
  }

  final ValueListenable<CallState> _calls;
  final BatterySystem _system;
  final Settings _settings;

  /// The channel of the call. Null if there is none, or for the call of a guest.
  final String? Function() _channelOf;

  /// Whoever comes back to the same call this soon, such as after a lost connection, is still
  /// in it.
  static const _pause = Duration(minutes: 1);

  BatteryTally? _tally;
  Duration? _endedAt;
  String? _channelId;
  var _isInCall = false;
  var _isDisposed = false;

  /// In the call so far. Null outside one, and while there is too little to say.
  BatteryUse? get soFar => _isInCall ? _tally?.use : null;

  /// In the last call, if that was in this channel.
  BatteryUse? lastIn(String channelId) =>
      !_isInCall && _settings.triesLater && channelId == _channelId
      ? _tally?.use
      : null;

  /// Keeps the order of what the system is asked.
  Future<void> _asked = Future.value();

  void _ask(Future<void> Function() what) => _asked = _asked.then((_) async {
    try {
      await what();
    } on PlatformException {
      // Then there are no numbers.
    }
  });

  void _follow() {
    final isInCall =
        _settings.triesLater && _calls.value.phase != CallPhase.idle;
    if (isInCall == _isInCall) {
      // A moderator can move this person to another channel.
      if (isInCall) _channelId = _channelOf() ?? _channelId;
      return;
    }
    _isInCall = isInCall;
    if (isInCall) {
      final channelId = _channelOf();
      final isSame = channelId == _channelId;
      _channelId = channelId;
      _ask(() => _begin(isSame: isSame));
    } else {
      _ask(_end);
    }
    notifyListeners();
  }

  Future<void> _begin({required bool isSame}) async {
    await _system.start();
    final now = await _system.read();
    final endedAt = _endedAt;
    if (!isSame ||
        now == null ||
        endedAt == null ||
        now.at - endedAt > _pause) {
      _tally = null;
    }
    _endedAt = null;
    if (now != null) _add(now);
  }

  Future<void> _end() async {
    final now = await _system.read();
    await _system.stop();
    _endedAt = now?.at;
    if (now != null) _add(now);
  }

  /// Brings [soFar] up to date.
  void look() => _ask(() async {
    if (!_isInCall) return;
    if (await _system.read() case final now?) _add(now);
  });

  void _add(BatteryReading now) {
    (_tally ??= BatteryTally()).add(now);
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _calls.removeListener(_follow);
    _settings.removeListener(_follow);
    _system.onPlug = null;
    if (_isInCall) _ask(_system.stop);
    super.dispose();
  }
}
