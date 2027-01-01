import 'package:flutter/services.dart';

import 'starter.dart';

const _channel = MethodChannel('null9/start');

/// Hears from Android when the person opens Null9 from the home screen or the list of apps.
/// There, `main` also runs without a screen, such as after the phone started.
///
/// The other half is `StartChannel` on Android.
void watchPhoneStarts(Starter starter) =>
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'started') starter.personStarted();
    });
