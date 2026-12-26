import 'dart:async';

import '../call/call_service.dart';
import 'settings.dart';

/// How loud each person is on this device, in every call.
class CallVolumes {
  CallVolumes(this._calls, this._settings) {
    _calls.state.addListener(_apply);
    _apply();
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

  double of(CallPerson person) =>
      _chosen[person.userId] ??
      (_settings.choice<num>(_name(person.userId))?.toDouble() ?? 1).clamp(
        0,
        loudest,
      );

  /// Changes it for now, such as while a slider moves.
  void change(CallPerson person, double volume) {
    _chosen[person.userId] = volume;
    _apply();
  }

  /// Keeps it for later calls too.
  void keep(CallPerson person) {
    final volume = of(person);
    _settings.setChoice(_name(person.userId), volume == 1 ? null : volume);
  }

  /// Someone can be in the call with two devices, and can come back later.
  void _apply() {
    for (final person in _calls.state.value.people) {
      if (person.isMe || person.volume == of(person)) continue;
      unawaited(_calls.setVolume(person, of(person)));
    }
  }

  void dispose() => _calls.state.removeListener(_apply);
}
