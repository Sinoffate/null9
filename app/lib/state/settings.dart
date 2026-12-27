import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../theme/look.dart';
import '../theme/theme_file.dart';

/// Where [Settings] are kept between two starts of the app.
abstract interface class SettingsStore {
  /// Null if nothing was saved, or it can't be read.
  Future<String?> load();

  /// Answers whether it worked.
  Future<bool> save(String text);
}

/// Keeps the settings in a file of the app's own.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore([this._folder = getApplicationSupportDirectory]);

  final Future<Directory> Function() _folder;

  Future<File> _file() async => File('${(await _folder()).path}/settings.json');

  @override
  Future<String?> load() async {
    try {
      final file = await _file();
      return await file.exists() ? await file.readAsString() : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<bool> save(String text) async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      // Losing power halfway must not damage the settings from before.
      final fresh = File('${file.path}.new');
      await fresh.writeAsString(text, flush: true);
      await fresh.rename(file.path);
      return true;
    } on Exception {
      return false;
    }
  }
}

/// When profile pictures move.
enum PictureMotion {
  always,

  /// While someone points at them, and in an open profile.
  pointedAt,
  never,
}

/// What a person chose on this device, whoever is signed in.
///
/// Nothing secret belongs here: the file is not encrypted.
class Settings extends ChangeNotifier {
  Settings(this._store);

  final SettingsStore _store;
  Look _look = Look.standard;
  List<Look> _themes = const [];
  final Map<String, Object> _choices = {};

  /// Whether the last change could not be kept.
  bool hasFailed = false;

  /// How the app looks now.
  Look get look => _look;
  set look(Look look) {
    if (look == _look) return;
    _look = look;
    _changed();
  }

  static const _roleColours = 'look.role_colors';

  /// Whether names have the colour of the person's role.
  bool get showsRoleColours => choice<bool>(_roleColours) ?? true;
  set showsRoleColours(bool shows) =>
      setChoice(_roleColours, shows ? null : false);

  static const _motion = 'pictures.motion';

  /// When profile pictures move, outside an open profile.
  PictureMotion get pictureMotion =>
      PictureMotion.values.asNameMap()[choice<String>(_motion)] ??
      PictureMotion.pointedAt;
  set pictureMotion(PictureMotion motion) => setChoice(
    _motion,
    motion == PictureMotion.pointedAt ? null : motion.name,
  );

  static const _channelLooks = 'look.channel_looks';

  /// Whether channels have the emoji and colour that someone chose for them.
  bool get showsChannelLooks => choice<bool>(_channelLooks) ?? true;
  set showsChannelLooks(bool shows) =>
      setChoice(_channelLooks, shows ? null : false);

  static const _typing = 'typing.shared';

  /// Whether others see when this person is typing.
  bool get sharesTyping => choice<bool>(_typing) ?? true;
  set sharesTyping(bool shares) => setChoice(_typing, shares ? null : false);

  /// The themes that the person saved, oldest first.
  List<Look> get themes => _themes;

  /// Keeps [theme], in place of the one with the same name.
  void saveTheme(Look theme) {
    _themes = [
      for (final old in _themes)
        if (old.name != theme.name) old,
      theme,
    ];
    _changed();
  }

  /// Keeps a [theme] from someone else, under another name if one that is already here
  /// has the same. Answers with the theme as it is kept.
  Look keepTheme(Look theme) {
    final known = [...Look.readyMade, ..._themes];
    final name = theme.name;
    for (var n = 2; !known.contains(theme); n++) {
      if (known.every((other) => other.name != theme.name)) {
        saveTheme(theme);
        break;
      }
      theme = theme.copyWith(
        name: '${String.fromCharCodes(name.runes.take(34)).trimRight()} ($n)',
      );
    }
    return theme;
  }

  void deleteTheme(Look theme) {
    _themes = [
      for (final old in _themes)
        if (old != theme) old,
    ];
    _changed();
  }

  /// A small choice that another part of the app keeps here: a [bool], a [num]
  /// or a [String]. Null if there is none, or it has another type.
  T? choice<T extends Object>(String name) {
    final value = _choices[name];
    return value is T ? value : null;
  }

  void setChoice(String name, Object? value) {
    assert(value == null || value is bool || value is num || value is String);
    if (value == null) {
      _choices.remove(name);
    } else {
      _choices[name] = value;
    }
    _changed();
  }

  /// Removes the choices whose name starts with [prefix].
  void dropChoices(String prefix) {
    final before = _choices.length;
    _choices.removeWhere((name, _) => name.startsWith(prefix));
    if (_choices.length != before) _changed();
  }

  /// Takes what it can read. Anything else stays as in a new app.
  Future<void> load() async {
    final Object? saved;
    try {
      saved = jsonDecode(await _store.load() ?? '{}');
    } on FormatException {
      return;
    }
    if (saved is! Map) return;
    _look = _withNewSpacing(_theme(saved['look'])) ?? _look;
    if (saved['themes'] case final List<Object?> themes) {
      _themes = [for (final theme in themes) ?_theme(theme)];
    }
    if (saved['choices'] case final Map<String, Object?> choices) {
      for (final MapEntry(:key, :value) in choices.entries) {
        if (value is bool || value is num || value is String) {
          _choices[key] = value!;
        }
      }
    }
    notifyListeners();
  }

  /// Ready-made themes were roomy at first, and choosing a spacing gives a theme another
  /// name. So one that is roomy under its own name never had its spacing chosen.
  static Look? _withNewSpacing(Look? look) {
    if (look == null) return null;
    final compact = look.copyWith(spacing: Spacing.compact);
    return Look.readyMade.contains(compact) ? compact : look;
  }

  static Look? _theme(Object? json) {
    try {
      return themeFromJson(json);
    } on ThemeFileException {
      return null;
    }
  }

  bool _isSaving = false;
  bool _saveAgain = false;

  void _changed() {
    notifyListeners();
    _saveAgain = true;
    if (!_isSaving) unawaited(_save());
  }

  Future<void> _save() async {
    _isSaving = true;
    while (_saveAgain) {
      _saveAgain = false;
      final hasFailed = !await _store.save(
        jsonEncode({
          'look': themeToJson(_look),
          'themes': [for (final theme in _themes) themeToJson(theme)],
          'choices': _choices,
        }),
      );
      if (hasFailed != this.hasFailed) {
        this.hasFailed = hasFailed;
        notifyListeners();
      }
    }
    _isSaving = false;
  }
}
