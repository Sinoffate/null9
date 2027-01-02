import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What a phone says about the microphone while Null9 is not on the screen.
enum PhoneCall {
  none,
  open,
  muted,

  /// The phone rings or is in use. See `CallService.makeWay`.
  phoneBusy('PHONE_BUSY'),

  /// Since then, and the person has not unmuted themselves yet.
  mutedByPhone('MUTED_BY_PHONE'),

  /// Outside a call, those who watch hear the person.
  viewers;

  const PhoneCall([this._name]);

  /// What Android calls it, if that is not the same.
  final String? _name;

  static const _channel = MethodChannel('null9/background');
  static var _told = none;
  static var _toldOfListening = false;

  /// Keeps the sound of a call and the microphone while other apps are in front or the
  /// screen is off, and shows a notification meanwhile. The other half is
  /// `BackgroundService.kt`.
  static void tell(PhoneCall now) {
    if (now == _told) return;
    _told = now;
    _channel
        .invokeMethod<void>('call', now._name ?? now.name.toUpperCase())
        .ignore();
  }

  /// The same for the sound of a share whose picture is closed, in a call or not. "Stop" in
  /// that notification comes back through `Phone.listen`.
  static void tellListening(bool isListening) {
    if (isListening == _toldOfListening) return;
    _toldOfListening = isListening;
    _channel.invokeMethod<void>('listening', isListening).ignore();
  }

  @visibleForTesting
  static void forget() {
    _told = none;
    _toldOfListening = false;
  }
}
