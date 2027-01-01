import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/settings.dart';

/// What the tray of this desktop allows now.
typedef TraySupport = ({bool canClose, bool canMinimize});

/// Null9's icon in the tray, beside the clock. While the window is hidden there, the app
/// goes on as if it were minimized. The other half is `tray` in `linux/runner` and
/// `windows/runner`, which never hides the window without an icon to get it back.
class Tray {
  const Tray._();

  /// Null where windows can't hide.
  static Tray? get here => switch (defaultTargetPlatform) {
    TargetPlatform.windows || TargetPlatform.linux => const Tray._(),
    _ => null,
  };

  static const _channel = MethodChannel('null9/window');
  static const _minimize = 'tray.minimize';
  static const _close = 'tray.close';

  /// Whether minimizing hides the window in the tray.
  static bool minimizes(Settings settings) =>
      settings.choice<bool>(_minimize) ?? false;
  static void setMinimizes(Settings settings, bool value) =>
      settings.setChoice(_minimize, value ? true : null);

  /// Whether closing the window hides it in the tray, instead of ending the app.
  static bool closes(Settings settings) =>
      settings.choice<bool>(_close) ?? false;
  static void setCloses(Settings settings, bool value) =>
      settings.setChoice(_close, value ? true : null);

  /// Does what [settings] say, now and after every change.
  void follow(Settings settings) {
    (bool, bool)? told;
    void tell() {
      final wanted = (minimizes(settings), closes(settings));
      if (wanted == told) return;
      told = wanted;
      unawaited(_ask('setTray', {'minimizes': wanted.$1, 'closes': wanted.$2}));
    }

    settings.addListener(tell);
    tell();
  }

  static var _saysCameraIsOn = false;
  static VoidCallback? _onStopCamera;

  /// Says in the icon's menu that others see this person, with an entry that calls
  /// [onStop]. The window that says so is out of sight then.
  void showCamera({required bool isOn, VoidCallback? onStop}) {
    _onStopCamera = isOn ? onStop : null;
    if (isOn == _saysCameraIsOn) return;
    _saysCameraIsOn = isOn;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'stopCamera') throw MissingPluginException();
      _onStopCamera?.call();
    });
    unawaited(_ask('setTrayCamera', isOn));
  }

  Future<TraySupport> support() async {
    final answer = await _ask('traySupport');
    return (
      canClose: answer?['canClose'] == true,
      canMinimize: answer?['canMinimize'] == true,
    );
  }

  static Future<Map<Object?, Object?>?> _ask(
    String method, [
    Object? about,
  ]) async {
    try {
      return await _channel.invokeMethod(method, about);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      // So it is in a runner without the other half.
      return null;
    }
  }
}
