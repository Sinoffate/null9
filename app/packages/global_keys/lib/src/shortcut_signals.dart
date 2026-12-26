import 'dart:async';

import 'hold_watcher.dart';

/// Turns the desktop's shortcut signals into "held" or "not held", and closes when it can
/// no longer be sure.
///
/// Measured on GNOME 50 and KDE Plasma 6.6, in issue 74:
///
/// - GNOME repeats "activated" while the key is held, until another key goes down.
/// - GNOME never reports the release when Shift, Ctrl or Alt went down after the talk key,
///   or when the overview or window switcher opened.
/// - KDE reports releases it should not, under the name of any of our combinations.
class ShortcutSignals {
  ShortcutSignals(this._state, {this.silenceLimit});

  final HeldState _state;

  /// How long to stay open without a sign that the key is still down. Null on desktops
  /// that always report the release.
  final Duration? silenceLimit;

  Timer? _silence;
  var _locked = false;

  void activated() {
    if (_locked) return;
    _state.set(true);
    final limit = silenceLimit;
    if (limit == null) return;
    _silence?.cancel();
    _silence = Timer(limit, release);
  }

  /// A release of any combination counts, because the desktop names the combination that is
  /// held at that moment, not the one that began it.
  void deactivated() => release();

  void lockChanged({required bool locked}) {
    _locked = locked;
    if (locked) release();
  }

  void release() {
    _silence?.cancel();
    _silence = null;
    _state.set(false);
  }
}
