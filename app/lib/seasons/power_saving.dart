import 'package:flutter/services.dart';

/// Whether an Android phone saves power, now and whenever that changes. The other half is
/// `PowerSaving.kt`, which only watches while someone listens.
Stream<bool> phonePowerSaving() =>
    const EventChannel('null9/power_saving')
        .receiveBroadcastStream()
        .map((savesPower) => savesPower == true);
