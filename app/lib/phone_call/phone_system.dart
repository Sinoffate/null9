import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The phone that Null9 runs on, as far as Android tells every app about it: whether it rings
/// or is in use, and never who calls.
abstract interface class PhoneSystem {
  /// Null on a computer.
  static PhoneSystem? forThisSystem() =>
      defaultTargetPlatform == TargetPlatform.android ? _ChannelSystem() : null;

  /// Called when it begins to ring, and a moment after it is free again.
  set onBusy(void Function(bool isBusy)? listener);

  /// Looks from now on, and says at once if it is busy already.
  Future<void> start();

  /// Says nothing any more, not even that it is free.
  Future<void> stop();
}

/// The other half is `PhoneWatch.kt`.
class _ChannelSystem implements PhoneSystem {
  _ChannelSystem() {
    _channel.setMethodCallHandler((call) async {
      if (call case MethodCall(method: 'busy', :final bool arguments)) {
        _listener?.call(arguments);
      }
    });
  }

  static const _channel = MethodChannel('null9/phone');

  void Function(bool isBusy)? _listener;

  @override
  set onBusy(void Function(bool isBusy)? listener) => _listener = listener;

  @override
  Future<void> start() => _channel.invokeMethod('start');

  @override
  Future<void> stop() => _channel.invokeMethod('stop');
}
