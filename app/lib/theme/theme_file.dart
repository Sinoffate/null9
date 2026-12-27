import 'dart:convert';
import 'dart:ui';

import 'look.dart';

/// The largest theme file that is read.
const largestThemeFile = 64 * 1024;
const longestThemeName = 40;

/// What the name of a theme file ends with.
const themeEnding = 'null9theme';

/// Why a theme was refused. [message] is for the user.
class ThemeFileException implements Exception {
  const ThemeFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _notATheme = ThemeFileException('This is not a Null9 theme.');
const _tooLarge = ThemeFileException('This file is too large for a theme.');

/// A theme as text that people can share.
String writeTheme(Look look) =>
    const JsonEncoder.withIndent('  ').convert(themeToJson(look));

/// Whether [look] uses something that came with version 2 of the file.
bool _isNew(Look look) =>
    look.scene != Scene.none || look.corners == Corners.raised;

/// A theme that uses nothing new stays readable for older versions of the app.
Map<String, Object> themeToJson(Look look) => {
  'null9_theme': _isNew(look) ? 2 : 1,
  'name': look.name,
  'colors': {
    'list': writeColour(look.list),
    'background': writeColour(look.background),
    'text': writeColour(look.text),
    'accent': writeColour(look.accent),
  },
  'layout': {
    'side': look.side.name,
    'spacing': look.spacing.name,
    'corners': look.corners.name,
    'text_size': look.textSize.name,
  },
  if (look.scene != Scene.none)
    'backdrop': {
      'scene': look.scene.name,
      'color': writeColour(look.sceneColour),
    },
};

/// A name for a theme file, without its ending, that works on every system.
String themeFileName(Look look) {
  final name = look.name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return name.isEmpty ? 'theme' : name;
}

/// Collects a theme file, and stops as soon as it is too large.
Future<List<int>> readThemeBytes(Stream<List<int>> parts) async {
  final bytes = <int>[];
  await for (final part in parts) {
    if (bytes.length + part.length > largestThemeFile) throw _tooLarge;
    bytes.addAll(part);
  }
  return bytes;
}

/// Reads a theme that may come from a stranger. Throws a [ThemeFileException]
/// at anything that [writeTheme] would not have written.
Look readTheme(List<int> bytes) {
  if (bytes.length > largestThemeFile) throw _tooLarge;
  try {
    return themeFromJson(jsonDecode(utf8.decode(bytes)));
  } on FormatException {
    throw _notATheme;
  }
}

Look themeFromJson(Object? json) {
  if (json case {'null9_theme': final int version} when version > 2) {
    throw const ThemeFileException(
      'This theme needs a newer version of Null9.',
    );
  }
  final hasScene = json is Map && json.containsKey('backdrop');
  final theme = _fields(json, {
    'null9_theme',
    'name',
    'colors',
    'layout',
    if (hasScene) 'backdrop',
  });
  final colours = _fields(theme['colors'], const {
    'list',
    'background',
    'text',
    'accent',
  });
  final layout = _fields(theme['layout'], const {
    'side',
    'spacing',
    'corners',
    'text_size',
  });
  final backdrop = hasScene
      ? _fields(theme['backdrop'], const {'scene', 'color'})
      : null;
  Color colour(String name, [Map<String, Object?>? from]) {
    final text = (from ?? colours)[name];
    return (text is String ? readColour(text) : null) ?? (throw _notATheme);
  }

  T choice<T extends Enum>(
    String name,
    List<T> choices, [
    Map<String, Object?>? from,
  ]) =>
      choices
          .where((choice) => choice.name == (from ?? layout)[name])
          .firstOrNull ??
      (throw _notATheme);

  final name = theme['name'];
  if (name is! String || themeNameProblem(name) != null) throw _notATheme;
  final look = Look(
    name: name,
    list: colour('list'),
    background: colour('background'),
    text: colour('text'),
    accent: colour('accent'),
    side: choice('side', ListSide.values),
    spacing: choice('spacing', Spacing.values),
    corners: choice('corners', Corners.values),
    textSize: choice('text_size', TextSize.values),
  );
  final Look whole;
  if (backdrop == null) {
    whole = look;
  } else {
    final scene = choice('scene', Scene.values, backdrop);
    if (scene == Scene.none) throw _notATheme;
    whole = look.copyWith(scene: scene, sceneColour: colour('color', backdrop));
  }
  if (theme['null9_theme'] != (_isNew(whole) ? 2 : 1)) throw _notATheme;
  return whole;
}

/// The fields of [json], which must be exactly [names].
Map<String, Object?> _fields(Object? json, Set<String> names) {
  if (json is! Map<String, Object?> ||
      json.length != names.length ||
      !names.every(json.containsKey)) {
    throw _notATheme;
  }
  return json;
}

/// Characters that show nothing or change the order of the text around them.
final _hidden = RegExp(r'[\p{C}\p{Zl}\p{Zp}]', unicode: true);

/// What is wrong with [name] as the name of a theme, or null.
String? themeNameProblem(String name) {
  if (name.trim().isEmpty) return 'Give the theme a name.';
  if (name.trim() != name || _hidden.hasMatch(name)) {
    return 'Use plain letters, numbers and symbols.';
  }
  if (name.runes.length > longestThemeName) {
    return 'Use at most $longestThemeName characters.';
  }
  return null;
}

String writeColour(Color colour) =>
    '#${(colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

final _colour = RegExp(r'^#[0-9a-fA-F]{6}$');

/// Null unless [text] is a colour such as `#0d2b2f`.
Color? readColour(String text) => _colour.hasMatch(text)
    ? Color(0xFF000000 | int.parse(text.substring(1), radix: 16))
    : null;
