import 'dart:io';

import 'package:dbus/dbus.dart';

import 'held_keys.dart';
import 'hold_trigger.dart';
import 'hold_watcher.dart';
import 'hotkey.dart';
import 'hotkey_watcher.dart';
import 'idle_time.dart';
import 'light_or_dark.dart';
import 'lock_aware_watcher.dart';
import 'polling_held_keys.dart';
import 'polling_hotkeys.dart';
import 'polling_watcher.dart';
import 'portal_shortcuts.dart';
import 'screen_lock.dart';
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

  /// Null when this system has no way to do it. [nameOf] gives an action the name that a
  /// Wayland desktop shows to the person.
  KeyWatchers? createWatchers({
    required String appId,
    required String Function(String action) nameOf,
  }) {
    switch (this) {
      case windows:
        return KeyWatchers(
          talk: PollingWatcher(WindowsReader.open),
          held: PollingHeldKeys(WindowsReader.open),
          hotkeys: PollingHotkeys(WindowsReader.open),
        );
      case x11:
        return KeyWatchers(
          talk: LockAwareWatcher(PollingWatcher(X11Reader.open)),
          held: PollingHeldKeys(
            X11Reader.open,
            lock: ScreenLock(DBusClient.session),
          ),
          hotkeys: PollingHotkeys(
            X11Reader.open,
            lock: ScreenLock(DBusClient.session),
          ),
        );
      case wayland:
        final portal = PortalShortcuts(
          appId: appId,
          nameOf: nameOf,
          silenceLimit: losesReleases(Platform.environment)
              ? defaultSilenceLimit
              : null,
          trustsReleases: reportsReleases(Platform.environment),
        );
        return KeyWatchers(
          talk: portal.talk,
          held: portal.held,
          hotkeys: portal.hotkeys,
          onChosen: portal.choose,
        );
      case none:
        return null;
    }
  }

  /// How long nobody has used this computer, in any app. Null where the system does not say,
  /// which never means that they are away. It does not tell what was used, or in which app.
  Future<Duration?> idleTime() async {
    try {
      return switch (this) {
        windows => readWindowsIdle(),
        x11 => readX11Idle(),
        // An X11 server for older apps runs here too, but notices only input for those.
        wayland => await desktopIdle(DBusClient.session),
        none => null,
      };
    } on Object {
      // Such as a library that is not installed.
      return null;
    }
  }

  /// Whether this system says if it is light or dark. Some Linux desktops don't, and Flutter
  /// calls them light.
  Future<bool> saysLightOrDark() async => switch (this) {
    windows || none => true,
    x11 || wayland => await desktopSaysLightOrDark(DBusClient.session),
  };

  /// GNOME can lose the release of the key. See issue 74. KDE does not, and no other
  /// desktop has been tested, so they get the limit too.
  static bool losesReleases(Map<String, String> environment) =>
      !_isDesktop('KDE', environment);

  /// Whether a release that the desktop reports is always one. KDE Plasma 6.6 also reports
  /// one when another key goes up. See issue 74. No other desktop than GNOME has been
  /// tested, so this trusts none of them.
  static bool reportsReleases(Map<String, String> environment) =>
      _isDesktop('GNOME', environment);

  static bool _isDesktop(String name, Map<String, String> environment) =>
      (environment['XDG_CURRENT_DESKTOP'] ?? '')
          .toUpperCase()
          .split(':')
          .contains(name);

  /// A shorter limit cuts off long sentences spoken while pressing other keys. A longer one
  /// leaves the microphone open for longer after the desktop loses a release.
  static const defaultSilenceLimit = Duration(seconds: 10);
}

/// Watches a person's keys on this system.
class KeyWatchers {
  const KeyWatchers({
    required this.talk,
    required this.held,
    required this.hotkeys,
    this.onChosen,
  });

  final HoldWatcher talk;

  /// The other keys that the person holds.
  final HeldKeysWatcher held;
  final HotkeyWatcher hotkeys;

  /// Says which keys the person uses, before any of them starts and after every change.
  /// Wayland desktops want to hear about all of them at once. Null where nobody asks.
  final void Function({
    required HoldTrigger? talkKey,
    required Map<String, HoldTrigger> held,
    required Map<String, Hotkey> hotkeys,
  })?
  onChosen;

  /// Whether all keys start together or not at all.
  bool get asksForAllAtOnce => onChosen != null;
}
