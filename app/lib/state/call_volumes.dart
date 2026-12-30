import 'dart:async';

import '../call/call_service.dart';
import 'settings.dart';

/// How loud this person hears the sounds that others play, from 0 to 1. It stays on this
/// device.
extension SoundboardVolume on Settings {
  static const _name = 'soundboard.heard';

  double get soundboardVolume =>
      (choice<num>(_name)?.toDouble() ?? 1).clamp(0, 1);
  set soundboardVolume(double volume) => setChoice(_name, volume);
}

/// How loud each person and all soundboards are on this device, in every call.
class CallVolumes {
  CallVolumes(this._calls, this._settings) {
    _calls.state.addListener(_apply);
    _settings.addListener(_applySoundboards);
    _apply();
    _applySoundboards();
  }

  /// Twice as loud as normal.
  static const loudest = 2.0;

  final CallService _calls;
  final Settings _settings;

  /// What was chosen since the app started, by user id.
  final Map<String, double> _chosen = {};

  static const _prefix = 'volume.';
  static String _name(String userId) => '$_prefix$userId';

  /// Removes what was kept about everyone.
  static void forget(Settings settings) => settings.dropChoices(_prefix);

  double of(String userId) =>
      _chosen[userId] ??
      (_settings.choice<num>(_name(userId))?.toDouble() ?? 1).clamp(0, loudest);

  /// Changes it for now, such as while a slider moves.
  void change(String userId, double volume) {
    _chosen[userId] = volume;
    _apply();
  }

  /// Keeps it for later calls too.
  void keep(String userId) {
    final volume = of(userId);
    _settings.setChoice(_name(userId), volume == 1 ? null : volume);
  }

  /// Someone can be in the call with two devices, and can come back later.
  void _apply() {
    for (final person in _calls.state.value.people) {
      final volume = of(person.userId);
      if (person.isMe || person.volume == volume) continue;
      unawaited(_calls.setVolume(person, volume));
    }
  }

  double? _soundboards;

  void _applySoundboards() {
    final volume = _settings.soundboardVolume;
    if (volume == _soundboards) return;
    _soundboards = volume;
    unawaited(_calls.setSoundboardVolume(volume));
  }

  void dispose() {
    _calls.state.removeListener(_apply);
    _settings.removeListener(_applySoundboards);
  }
}
