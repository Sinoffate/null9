import 'package:flutter/foundation.dart';

import 'call_service.dart';

/// Lets those who only watch what this device shares hear the person too. See "The voice
/// of the sharer" in `docs/watch-keys.md`.
abstract interface class ViewerVoice {
  ValueListenable<ViewerVoiceState> get state;

  /// Whether the person can turn it on now: this device shares something, and is in no
  /// call of another channel.
  bool get canTurnOn;

  /// Lets the viewers of the share that goes on now hear the microphone whenever it is
  /// open. It never opens a muted one. Throws a [CallException] if it does not work.
  Future<void> turnOn();

  /// Nothing goes to them any more when this returns. [why] is for the person, if they did
  /// not ask for it.
  void turnOff([String? why]);
}

@immutable
class ViewerVoiceState {
  const ViewerVoiceState({
    this.isOn = false,
    this.isReady = false,
    this.isOpen = false,
    this.notice,
  });

  /// It goes off with the share, and is off at the start of the next one.
  final bool isOn;

  /// Whether it is connected and encrypted. Without viewers nothing is sent.
  final bool isReady;

  /// Whether viewers hear what the microphone picks up now.
  final bool isOpen;

  /// Why it went off by itself. Null once it is on again.
  final String? notice;

  (bool, bool, bool, String?) get _all => (isOn, isReady, isOpen, notice);
  @override
  bool operator ==(Object other) =>
      other is ViewerVoiceState && other._all == _all;
  @override
  int get hashCode => _all.hashCode;
}
