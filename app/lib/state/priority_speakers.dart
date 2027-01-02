import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'session.dart';
import 'settings.dart';

/// What this person hears of priority speakers. It stays on this device.
class PriorityChoices {
  const PriorityChoices(this._settings);

  final Settings _settings;

  static const _follow = 'priority.follow';
  static const _quieter = 'priority.quieter';
  static const _known = 'priority.known';

  /// Whether the others get quieter at all.
  bool get isFollowing => _settings.choice<bool>(_follow) ?? true;
  set isFollowing(bool follow) =>
      _settings.setChoice(_follow, follow ? null : false);

  /// How much quieter, where 0 is not at all and 1 is silent.
  double get quieter =>
      (_settings.choice<num>(_quieter)?.toDouble() ?? 0.6).clamp(0, 1);
  set quieter(double quieter) => _settings.setChoice(_quieter, quieter);

  /// Whether they have been told what a priority speaker is.
  bool get isKnown => _settings.choice<bool>(_known) ?? false;
  void learn() => _settings.setChoice(_known, true);

  /// How loud the others stay.
  double get others => isFollowing ? 1 - quieter : 1;
}

/// The priority speakers in the call that this device is in. The Null9 server says who
/// they are. When they talk is measured on this device.
class PrioritySpeakers extends ChangeNotifier {
  PrioritySpeakers(this._session, this._settings)
    : choices = PriorityChoices(_settings) {
    _session.addListener(_update);
    _settings.addListener(_update);
    _update();
  }

  final Session _session;
  final Settings _settings;
  final PriorityChoices choices;

  var _speakers = const <String>{};
  double? _others;
  String? _channelId;

  /// What this person asked for, until the server says that it is so.
  bool? _asked;

  String get _me => _session.account.id;

  bool isOne(String userId) => _speakers.contains(userId);

  /// Whether this person is one.
  bool get isOn => isOne(_me);

  /// Whether this person may become one in this call.
  bool get isAllowed => _session.callChannel?.may('priority_speaker') ?? false;

  /// The names of the other ones.
  List<String> get names => [
    for (final id in _speakers)
      if (id != _me) _session.nameOf(id, serverId: _session.callServerId),
  ];

  /// The first priority speaker that this person ever meets, to explain what happens.
  String? get toExplain =>
      choices.isKnown || !choices.isFollowing ? null : names.firstOrNull;

  /// Turns it on or off for this person. Answers with what went wrong, if anything did.
  Future<String?> toggle() async {
    final channelId = _channelId;
    if (channelId == null) return null;
    final on = !(_asked ?? isOn);
    _asked = on;
    try {
      await _session.api.setPrioritySpeaker(channelId, on: on);
      return null;
    } on ApiException catch (error) {
      if (_asked == on) _asked = null;
      return error.message;
    }
  }

  void _update() {
    if (_session.isCallElsewhere) return;
    final channelId = _session.callChannel?.id;
    if (channelId != _channelId) _asked = null;
    _channelId = channelId;
    final speakers = {
      for (final MapEntry(key: id, value: caller)
          in _session.callersInCall.entries)
        if (caller.isPriority) id,
    };
    if (speakers.contains(_me) == _asked) _asked = null;
    final others = choices.others;
    if (!setEquals(speakers, _speakers) || others != _others) {
      _speakers = speakers;
      _others = others;
      unawaited(_session.calls.setPrioritySpeakers(speakers, others: others));
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _session.removeListener(_update);
    _settings.removeListener(_update);
    super.dispose();
  }
}
