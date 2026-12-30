import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../theme/look.dart';
import 'settings.dart';

/// The settings that are the same on all of a person's devices, by the name that the server
/// knows them under. Everything else stays on its device, also if a server sends it.
///
/// The server can read these, and a dishonest one can change them. So nothing belongs here
/// that says something about other people, that decides what others get to know, hear or see
/// of this person, or that keeps them safe. Nor does what depends on the device, such as its
/// microphone, its keys or the size of its screen.
class SharedSettings {
  const SharedSettings(this._settings);

  final Settings _settings;

  static const _choices = <String, bool Function(Object value)>{
    'look.interface': _isWord,
    'look.role_colors': _isSwitch,
    'look.channel_looks': _isSwitch,
    'look.pets': _isSwitch,
    'pictures.motion': _isWord,
    'people.offline_folded': _isSwitch,
    'front_page.day': _isSwitch,
    'power_lines.is_day': _isSwitch,
    'voiceMessages.speed': _isNumber,
    'priority.follow': _isSwitch,
    'priority.quieter': _isNumber,
    'priority.known': _isSwitch,
    // How the last share was set up. See `SharePicks`.
    'share.aim': _isWord,
    'share.size': _isWord,
    'share.frame_rate': _isNumber,
  };

  static bool _isSwitch(Object value) => value is bool;
  static bool _isNumber(Object value) => value is num && value.isFinite;
  static bool _isWord(Object value) => value is String && value.length <= 100;

  /// The groups of channels that the person closed, by server and group.
  static const _closedGroups = 'closed_group.';
  static final _closedGroup = RegExp(
    r'^closed_group\.([0-9a-f-]{36})\.[a-z0-9-]{1,36}$',
  );

  static const _look = 'look';
  static const _themes = 'theme.';

  /// Each theme goes by a name of its own, so that two devices can add one at the same time.
  static String _nameOf(Look theme) =>
      '$_themes${sha256.convert(utf8.encode(theme.name)).toString().substring(0, 32)}';

  /// What each setting is here, as text that is the same for the same value. Leaves out what
  /// is as in a new app. Of closed groups, only those on [serverIds], because another server
  /// must not hear of them.
  Map<String, String> read(Set<String> serverIds) => {
    if (_settings.look != Look.standard) _look: _write(_settings.look),
    for (final theme in _settings.themes) _nameOf(theme): _write(theme),
    for (final name in [
      ..._choices.keys,
      ..._settings.choicesWith(_closedGroups),
    ])
      if (_settings.choice<Object>(name) case final value?
          when _isShared(name, value, serverIds))
        name: textOf(value),
  };

  String _write(Look look) => textOf(_settings.toShared(look));

  static bool _isShared(String name, Object value, Set<String> serverIds) {
    if (_choices[name] case final fits?) return fits(value);
    final serverId = _closedGroup.firstMatch(name)?[1];
    return serverIds.contains(serverId) && value == true;
  }

  static bool _isLook(String name) => name == _look || isTheme(name);
  static bool isTheme(String name) => name.startsWith(_themes);

  /// The looks among [values], which come from the server. Leaves out any that this version
  /// can't read, or that has another name than it says.
  Future<Map<String, Look>> looksIn(Map<String, Object?> values) async => {
    for (final MapEntry(key: name, :value) in values.entries)
      if (_isLook(name) && value != null)
        if (await _settings.fromShared(value) case final look?)
          if (name == _look || name == _nameOf(look)) name: look,
  };

  /// Makes the setting [name] what the server says, unless it is none that is shared or this
  /// version can't use [value]. Null is as in a new app. [looks] is from [looksIn].
  void take(
    String name,
    Object? value,
    Map<String, Look> looks,
    Set<String> serverIds,
  ) {
    if (_isLook(name)) {
      final look = looks[name];
      if (value != null && look == null) return;
      if (name == _look) {
        _settings.look = look ?? Look.standard;
      } else if (look != null) {
        _settings.saveTheme(look);
      } else {
        for (final theme in _settings.themes) {
          if (_nameOf(theme) == name) _settings.deleteTheme(theme);
        }
      }
      return;
    }
    final isKnown =
        _choices.containsKey(name) ||
        serverIds.contains(_closedGroup.firstMatch(name)?[1]);
    if (isKnown && (value == null || _isShared(name, value, serverIds))) {
      _settings.setChoice(name, value);
    }
  }

  /// The look or saved theme that [name] stands for here, or null.
  Look? lookAt(String name) => name == _look
      ? _settings.look
      : _settings.themes.where((theme) => _nameOf(theme) == name).firstOrNull;

  /// The same text for the same JSON, whatever the order of its fields.
  static String textOf(Object? json) => jsonEncode(_sorted(json));

  static Object? _sorted(Object? json) => switch (json) {
    final Map<Object?, Object?> map => {
      for (final key in map.keys.cast<String>().toList()..sort())
        key: _sorted(map[key]),
    },
    final List<Object?> list => [for (final one in list) _sorted(one)],
    _ => json,
  };
}
