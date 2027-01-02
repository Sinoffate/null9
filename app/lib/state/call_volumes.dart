import 'dart:async';

import 'package:flutter/foundation.dart';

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

/// How loud everyone is during a game, as a part of what each person has.
extension EveryoneVolume on Settings {
  static const _name = 'games.everyone';

  /// 1 unless [CallVolumes.forNow] says otherwise.
  double get everyoneVolume =>
      (choice<num>(_name)?.toDouble() ?? 1).clamp(0, 1);
}

/// How loud each person and all soundboards are on this device, in every call.
class CallVolumes {
  /// With [state], only while the call there is the one that they are for. Those whom
  /// [canKeep] denies are as loud as chosen until the call ends.
  CallVolumes(
    this._calls,
    this._settings, {
    ValueListenable<CallState>? state,
    bool Function(String userId)? canKeep,
  }) : _state = state ?? _calls.state,
       _canKeep = canKeep ?? ((_) => true) {
    _state.addListener(_apply);
    _settings.addListener(_onSettings);
    _apply();
    _applySoundboards();
  }

  /// Twice as loud as normal.
  static const loudest = 2.0;

  final CallService _calls;
  final Settings _settings;
  final ValueListenable<CallState> _state;
  final bool Function(String userId) _canKeep;

  /// What was chosen and not kept yet, by user id.
  final Map<String, double> _chosen = {};

  static const _prefix = 'volume.';
  static String _name(String userId) => '$_prefix$userId';

  /// Removes what was kept about everyone.
  static void forget(Settings settings) => settings.dropChoices(_prefix);

  /// These volumes as [Settings.choicesForNow]. [people] are by user id, and [everyone]
  /// comes on top of what each person has. Null leaves a volume as it is.
  static Map<String, Object> forNow({
    Map<String, double> people = const {},
    double? everyone,
    double? soundboards,
  }) => {
    for (final MapEntry(:key, :value) in people.entries) _name(key): value,
    EveryoneVolume._name: ?everyone,
    SoundboardVolume._name: ?soundboards,
  };

  /// What the person chose for someone. [EveryoneVolume] comes on top.
  double of(String userId) =>
      _chosen[userId] ??
      (_settings.choice<num>(_name(userId))?.toDouble() ?? 1).clamp(0, loudest);

  /// What a game makes of every volume now. It can change with [changes].
  double get everyone => _settings.everyoneVolume;
  Listenable get changes => _settings;

  /// Changes it for now, such as while a slider moves.
  void change(String userId, double volume) {
    _chosen[userId] = volume;
    _apply();
  }

  /// Keeps it for later calls too.
  void keep(String userId) {
    if (!_canKeep(userId)) return;
    final volume = of(userId);
    _chosen.remove(userId);
    _settings.setChoice(_name(userId), volume == 1 ? null : volume);
  }

  /// Someone can be in the call with two devices, and can come back later.
  void _apply() {
    final everyone = _settings.everyoneVolume;
    for (final person in _state.value.people) {
      final volume = of(person.userId) * everyone;
      if (person.isMe || person.volume == volume) continue;
      unawaited(_calls.setVolume(person, volume));
    }
  }

  void _onSettings() {
    _apply();
    _applySoundboards();
  }

  double? _soundboards;

  void _applySoundboards() {
    final volume = _settings.soundboardVolume;
    if (volume == _soundboards) return;
    _soundboards = volume;
    unawaited(_calls.setSoundboardVolume(volume));
  }

  void dispose() {
    _state.removeListener(_apply);
    _settings.removeListener(_onSettings);
  }
}
