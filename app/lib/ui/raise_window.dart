import 'package:flutter/services.dart';

/// Brings the window to the front, as far as the system allows. The other half is in
/// `linux/runner` and `windows/runner`.
Future<void> raiseWindow() => _tell('raise');

/// Flashes the window on the taskbar until the person opens it. Does nothing while it is in
/// front, and where the system has no such thing, as under Wayland.
Future<void> flashWindow() => _tell('flash');

Future<void> _tell(String what) async {
  try {
    await const MethodChannel('null9/window').invokeMethod<void>(what);
  } on PlatformException {
    // Whatever needed the window is there once the person opens it.
  } on MissingPluginException {
    // So it is in a runner without the other half.
  }
}
