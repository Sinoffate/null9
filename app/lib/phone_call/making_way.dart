import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import 'phone_system.dart';

/// Makes way for a phone call while the person is in a call of Null9, streams, or lets
/// viewers hear them. What that does is in [CallService.makeWay].
class MakingWay extends ChangeNotifier {
  MakingWay({
    required this.calls,
    required this._system,
    required this._settings,
    required this._signOpen,
  }) {
    _system.onBusy = _onBusy;
    _what.addListener(_follow);
    _settings.addListener(_follow);
    _follow();
  }

  final CallService calls;
  final PhoneSystem _system;
  final Settings _settings;

  /// Plays the sound for an open microphone to its end.
  final Future<void> Function() _signOpen;

  late final Listenable _what = Listenable.merge([
    calls.state,
    calls.streaming.state,
    calls.viewerVoice.state,
  ]);

  static const _on = 'phone.makes_way';
  static const _opens = 'phone.unmutes';

  /// Whether the person wants it. It is on at first.
  static bool isOnIn(Settings settings) =>
      settings.triesLater && (settings.choice<bool>(_on) ?? true);

  bool get isOn => isOnIn(_settings);
  set isOn(bool isOn) {
    _settings.setChoice(_on, isOn ? null : false);
    notifyListeners();
  }

  /// Whether the microphone opens again by itself. It is off at first.
  bool get unmutes => _settings.choice<bool>(_opens) ?? false;
  set unmutes(bool unmutes) {
    _settings.setChoice(_opens, unmutes ? true : null);
    notifyListeners();
  }

  var _isLooking = false;
  var _isBusy = false;

  void _follow() {
    final isNeeded =
        isOn &&
        (calls.state.value.phase != CallPhase.idle ||
            calls.streaming.state.value.isOn ||
            calls.viewerVoice.state.value.isOn);
    if (isNeeded != _isLooking) {
      _isLooking = isNeeded;
      unawaited(isNeeded ? _system.start() : _system.stop());
      if (!isNeeded && _isBusy) {
        _isBusy = false;
        // They turned it off meanwhile, or nothing is left to wait for.
        unawaited(calls.endWay());
      }
    }
    // Whatever began since then.
    if (_isBusy) _makeWay();
  }

  void _makeWay() {
    final call = calls.state.value;
    final stream = calls.streaming.state.value;
    if (call.phase != CallPhase.idle && !call.phone.isBusy ||
        stream.isOn && !stream.isHeld ||
        calls.viewerVoice.state.value.isOn && call.phase == CallPhase.idle) {
      calls.makeWay();
    }
  }

  void _onBusy(bool isBusy) {
    if (!_isLooking || isBusy == _isBusy) return;
    _isBusy = isBusy;
    if (isBusy) return _makeWay();
    unawaited(_endWay());
  }

  Future<void> _endWay() async {
    try {
      await calls.endWay(opensAfter: unmutes ? _signOpen : null);
    } on CallException {
      // They are still muted, and the call says so.
    }
  }

  @override
  void dispose() {
    _what.removeListener(_follow);
    _settings.removeListener(_follow);
    _system.onBusy = null;
    if (_isLooking) unawaited(_system.stop());
    super.dispose();
  }
}
