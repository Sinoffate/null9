import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import 'headset_choice.dart';
import 'headset_system.dart';

/// What a person can do to their call right now, as their screen would let them. See
/// `CallActions`. [mute] answers null while they can't, such as when a moderator muted them.
typedef HeadsetActions = ({
  Future<void> Function()? Function() mute,
  Future<void> Function() leave,
});

/// How trying the button goes.
enum HeadsetTry { no, waiting, sentCall, sentPlay, nothing }

/// Does what the person chose when they press the button on their headset during a call.
class HeadsetButtons extends ChangeNotifier {
  HeadsetButtons({
    required this.calls,
    required this.system,
    required this._settings,
    required this._withSign,
  }) : _choice = HeadsetChoice.load(_settings) {
    system.onSign = _onSign;
    calls.state.addListener(_follow);
    _settings.addListener(_follow);
    _follow();
  }

  final CallService calls;
  final HeadsetSystem system;
  final Settings _settings;

  /// Does something to the microphone, and always plays the sound for open or for muted.
  final Future<void> Function(Future<void> Function()? action) _withSign;

  /// Set while there is a screen for a server.
  HeadsetActions? actions;

  /// For the call of a guest. They come first, because the call on this device is that one.
  HeadsetActions? guestActions;

  /// A press can arrive twice, as two buttons.
  static const oncePer = Duration(milliseconds: 300);

  /// How long to wait for the button when the person tries it. On a phone, they can turn the
  /// screen off to try that too.
  Duration get tryTime => Duration(seconds: system.playIsInstead ? 30 : 10);

  HeadsetChoice get choice => _choice;
  HeadsetChoice _choice;

  HeadsetTry get tried => _tried;
  HeadsetTry _tried = HeadsetTry.no;
  Timer? _trying;

  /// How long the test still waits.
  int get secondsLeft => _secondsLeft;
  var _secondsLeft = 0;

  /// Where only one of the buttons can arrive, the second half of the test is for play.
  bool get triesPlay =>
      system.playIsInstead && _secondsLeft * 2 <= tryTime.inSeconds;

  /// What the system was asked for. Null while nothing is.
  bool? _asked;
  bool? _toldMuted;
  Timer? _justPressed;
  var _isBusy = false;

  bool get _isInCall => switch (calls.state.value.phase) {
    CallPhase.inCall || CallPhase.reconnecting => true,
    CallPhase.idle || CallPhase.joining => false,
  };

  bool get _isMuted {
    final state = calls.state.value;
    return state.isMuted || !state.maySpeak;
  }

  void change(HeadsetChoice choice) {
    if (choice == _choice) return;
    _choice = choice..save(_settings);
    _follow();
    notifyListeners();
  }

  /// Asks the system for the button only while a press would do something.
  void _follow() {
    final isTrying = _tried == HeadsetTry.waiting;
    final wanted = isTrying
        // Whatever comes tells the person something.
        ? !system.playIsInstead || triesPlay
        : _isInCall && _settings.triesLater && _choice.use != HeadsetUse.nothing
        ? _choice.usesPlay
        : null;
    if (wanted != _asked) {
      _asked = wanted;
      _toldMuted = _isMuted;
      unawaited(
        wanted == null
            ? system.stop()
            : system.start(usesPlay: wanted, isMuted: _isMuted),
      );
    } else if (wanted != null && _toldMuted != _isMuted) {
      _tellMuted();
    }
  }

  void _tellMuted() {
    _toldMuted = _isMuted;
    unawaited(system.tellMuted(_isMuted));
  }

  Future<void> _onSign(HeadsetSign sign) async {
    if (_tried == HeadsetTry.waiting) {
      _endTry(
        sign is HeadsetPress && sign.isPlay
            ? HeadsetTry.sentPlay
            : HeadsetTry.sentCall,
      );
      // It changes nothing for the others, so the system must not count it either.
      if (_asked != null) _tellMuted();
      return;
    }
    if (!_isInCall || _isBusy || (_justPressed?.isActive ?? false)) return;
    if (sign is HeadsetPress && sign.isPlay && !_choice.usesPlay) return;
    _justPressed = Timer(oncePer, () {});
    _isBusy = true;
    try {
      await _do(sign);
    } finally {
      _isBusy = false;
      // Also if nothing changed here, because the system counted the press.
      if (_asked != null) _tellMuted();
    }
  }

  Future<void> _do(HeadsetSign sign) async {
    final actions = guestActions ?? this.actions;
    if (actions == null) return;
    switch (_choice.use) {
      case HeadsetUse.nothing:
        break;
      case HeadsetUse.mute:
        // It asks for what is so already. Toggling would do the opposite.
        if (sign is HeadsetMute && sign.isMuted == _isMuted) return;
        await _withSign(actions.mute());
      case HeadsetUse.leave:
        // A headset with a button for each says which one it was.
        if (sign is! HeadsetMute) await actions.leave();
    }
  }

  /// Waits for the button once. In a call this changes nothing for the others.
  void tryButton() {
    _trying?.cancel();
    _tried = HeadsetTry.waiting;
    _secondsLeft = tryTime.inSeconds;
    _trying = Timer.periodic(const Duration(seconds: 1), (_) {
      if (--_secondsLeft == 0) return _endTry(HeadsetTry.nothing);
      _follow();
      notifyListeners();
    });
    _follow();
    notifyListeners();
  }

  /// Ends the test, or takes its result off the screen.
  void endTry() => _endTry(HeadsetTry.no);

  void _endTry(HeadsetTry result) {
    if (_tried == result) return;
    _trying?.cancel();
    _tried = result;
    _justPressed = Timer(oncePer, () {});
    _follow();
    notifyListeners();
  }

  @override
  void dispose() {
    _trying?.cancel();
    _justPressed?.cancel();
    calls.state.removeListener(_follow);
    _settings.removeListener(_follow);
    system.onSign = null;
    if (_asked != null) unawaited(system.stop());
    super.dispose();
  }
}
