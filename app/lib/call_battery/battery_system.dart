import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'battery_use.dart';

/// The battery of the phone, as Android tells every app about it. What it says stays in
/// memory on this device: never send, log or keep it.
abstract interface class BatterySystem {
  /// Null on a computer.
  static BatterySystem? forThisSystem() =>
      defaultTargetPlatform == TargetPlatform.android ? _ChannelSystem() : null;

  /// Called when the phone is put on a charger, and when it is taken off.
  set onPlug(void Function(BatteryReading reading)? listener);

  /// Looks for that from now on, until [stop].
  Future<void> start();
  Future<void> stop();

  /// Null on a device without a battery, such as a TV.
  Future<BatteryReading?> read();
}

/// The other half is `BatteryWatch.kt`.
class _ChannelSystem implements BatterySystem {
  _ChannelSystem() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'plug') return;
      if (_reading(call.arguments as Map?) case final reading?) {
        _listener?.call(reading);
      }
    });
  }

  static const _channel = MethodChannel('null9/battery');

  void Function(BatteryReading reading)? _listener;

  @override
  set onPlug(void Function(BatteryReading reading)? listener) =>
      _listener = listener;

  @override
  Future<void> start() => _channel.invokeMethod('start');

  @override
  Future<void> stop() => _channel.invokeMethod('stop');

  @override
  Future<BatteryReading?> read() async =>
      _reading(await _channel.invokeMethod<Map>('read'));

  static BatteryReading? _reading(Map? values) => switch (values) {
    {
      'percent': final int percent,
      'isPluggedIn': final bool isPluggedIn,
      'at': final int at,
    } =>
      BatteryReading(
        percent: percent,
        isPluggedIn: isPluggedIn,
        at: Duration(milliseconds: at),
      ),
    _ => null,
  };
}
