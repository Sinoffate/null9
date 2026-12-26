import 'dart:io';

import 'hold_watcher.dart';
import 'lock_aware_watcher.dart';
import 'polling_watcher.dart';
import 'portal_watcher.dart';
import 'windows_reader.dart';
import 'x11_reader.dart';

/// How this system lets an app watch a key while another app is in front.
enum KeySystem {
  windows,
  x11,

  /// The desktop shows a prompt and has the last word on the key.
  wayland,

  /// Android, and Linux without a desktop.
  none;

  static KeySystem get current => detect(
    operatingSystem: Platform.operatingSystem,
    environment: Platform.environment,
  );

  static KeySystem detect({
    required String operatingSystem,
    required Map<String, String> environment,
  }) {
    if (operatingSystem == 'windows') return windows;
    if (operatingSystem != 'linux') return none;
    // Wayland desktops also start an X11 server for older apps. It hears only keys meant
    // for those apps, so look for Wayland first.
    if (environment['WAYLAND_DISPLAY'] case final name? when name.isNotEmpty) {
      return wayland;
    }
    if (environment['XDG_SESSION_TYPE'] == 'wayland') return wayland;
    if (environment['DISPLAY'] case final name? when name.isNotEmpty) {
      return x11;
    }
    return none;
  }

  /// Null when this system has no way to do it.
  HoldWatcher? createWatcher({required String appId}) => switch (this) {
    windows => PollingWatcher(WindowsReader.open),
    x11 => LockAwareWatcher(PollingWatcher(X11Reader.open)),
    wayland => PortalWatcher(
      appId: appId,
      silenceLimit: losesReleases(Platform.environment)
          ? defaultSilenceLimit
          : null,
    ),
    none => null,
  };

  /// GNOME can lose the release of the key. See issue 74. KDE does not, and no other
  /// desktop has been tested, so they get the limit too.
  static bool losesReleases(Map<String, String> environment) =>
      !(environment['XDG_CURRENT_DESKTOP'] ?? '')
          .toUpperCase()
          .split(':')
          .contains('KDE');

  /// A shorter limit cuts off long sentences spoken while pressing other keys. A longer one
  /// leaves the microphone open for longer after the desktop loses a release.
  static const defaultSilenceLimit = Duration(seconds: 10);
}
