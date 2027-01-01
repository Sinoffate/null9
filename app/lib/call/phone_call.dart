import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What a phone says about the microphone while Null9 is not on the screen.
enum PhoneCall {
  none,
  open,
  muted,

  /// Outside a call, those who watch hear the person.
  viewers;

  static const _channel = MethodChannel('null9/background');
  static var _told = none;

  /// Keeps the sound of a call and the microphone while other apps are in front or the
  /// screen is off, and shows a notification meanwhile. The other half is
  /// `BackgroundService.kt`.
  static void tell(PhoneCall now) {
    if (now == _told) return;
    _told = now;
    _channel.invokeMethod<void>('call', now.name.toUpperCase()).ignore();
  }

  @visibleForTesting
  static void forget() => _told = none;
}
