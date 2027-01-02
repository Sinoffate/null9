import 'package:null9/call_battery/battery_system.dart';
import 'package:null9/call_battery/battery_use.dart';

/// Stands in for the battery of a phone.
class FakeBattery implements BatterySystem {
  /// In order: "start", "stop" or "read".
  final asked = <String>[];

  /// Null for a device without a battery.
  int? percent = 81;
  var isPluggedIn = false;
  var at = Duration.zero;

  void Function(BatteryReading reading)? _listener;

  @override
  set onPlug(void Function(BatteryReading reading)? listener) =>
      _listener = listener;

  void pass(Duration time, {int? to}) {
    at += time;
    percent = to ?? percent;
  }

  void plug(bool isPluggedIn) {
    this.isPluggedIn = isPluggedIn;
    _listener?.call(_now!);
  }

  BatteryReading? get _now => switch (percent) {
    null => null,
    final percent => BatteryReading(
      percent: percent,
      isPluggedIn: isPluggedIn,
      at: at,
    ),
  };

  @override
  Future<void> start() async => asked.add('start');

  @override
  Future<void> stop() async => asked.add('stop');

  @override
  Future<BatteryReading?> read() async {
    asked.add('read');
    return _now;
  }
}
