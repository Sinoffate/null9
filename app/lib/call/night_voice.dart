import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

export 'package:voice_cleaner/voice_cleaner.dart' show VoiceLift;

enum NightVoiceState {
  off,
  on,

  /// On, and others hear the room too.
  loudRoom,

  /// It did not start. Others hear the person as they do without it.
  failed,

  /// The same, but it stopped in the middle of the call.
  stopped;

  bool get isOn => this == on || this == loudRoom;
}

/// Makes the person louder for the others while they talk softly. It lasts until they leave the
/// call. It opens no microphone, and nobody else gets to know of it.
class NightVoice {
  NightVoice({required this._onChanged, VoiceLift? lift})
    : _lift = lift ?? VoiceLift();

  static const _look = Duration(seconds: 1);

  final VoiceLift _lift;

  /// It went on or off.
  final void Function() _onChanged;

  Timer? _timer;

  ValueListenable<NightVoiceState> get state => _state;
  final _state = ValueNotifier(NightVoiceState.off);

  bool get isOn => _state.value.isOn;

  /// Phones have no place for it yet.
  bool get isSupported => _lift.isSupported;

  void turnOn() {
    if (isOn || !isSupported) return;
    if (!_lift.start()) return _set(NightVoiceState.failed);
    _timer = Timer.periodic(_look, (_) => _check());
    _set(NightVoiceState.on);
  }

  void turnOff() => _stop(NightVoiceState.off);

  void _check() {
    if (_lift.status == NightStatus.failed) {
      return _stop(NightVoiceState.stopped);
    }
    _set(_lift.isRoomLoud ? NightVoiceState.loudRoom : NightVoiceState.on);
  }

  void _stop(NightVoiceState after) {
    _timer?.cancel();
    _timer = null;
    if (isOn) _lift.stop();
    _set(after);
  }

  void _set(NightVoiceState state) {
    final wasOn = isOn;
    _state.value = state;
    if (isOn != wasOn) _onChanged();
  }
}
