import 'package:flutter/services.dart';

/// Brings the window to the front, as far as the system allows. The other half is in
/// `linux/runner` and `windows/runner`.
Future<void> raiseWindow() async {
  try {
    await const MethodChannel('null9/window').invokeMethod<void>('raise');
  } on PlatformException {
    // Whatever needed the window is there once the person opens it.
  } on MissingPluginException {
    // So it is in a runner without the other half.
  }
}
