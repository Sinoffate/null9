import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'game_activity.dart';
import 'windows_system.dart';

/// A game on this computer: either everything in a folder, or one program.
@immutable
class Game {
  const Game.inFolder(this.name, String this.folder, {this.steamApp})
    : program = null;
  const Game.program(this.name, String this.program)
    : folder = null,
      steamApp = null;

  final String name;
  final String? folder;

  /// Set for a game that the person added.
  final String? program;

  /// Steam's number for it, if it came from there.
  final int? steamApp;

  @override
  bool operator ==(Object other) =>
      other is Game &&
      other.name == name &&
      other.folder == folder &&
      other.program == program &&
      other.steamApp == steamApp;

  @override
  int get hashCode => Object.hash(name, folder, program, steamApp);
}

/// The games that Steam and the Epic launcher say they installed. Reads only their files on
/// this computer. Slow enough to run outside the main isolate.
List<Game> findInstalledGames() => [
  for (final folder in _steamFolders()) ...gamesOfSteam(folder),
  if (Platform.isWindows)
    ...gamesOfEpic(
      '${Platform.environment['ProgramData'] ?? r'C:\ProgramData'}'
      r'\Epic\EpicGamesLauncher\Data\Manifests',
    ),
];

Set<String> _steamFolders() {
  final home = Platform.environment['HOME'];
  final places = [
    if (Platform.isWindows)
      ?readUserRegistry(r'Software\Valve\Steam', 'SteamPath')
    else if (Platform.isLinux && home != null) ...[
      '$home/.steam/steam',
      '$home/.local/share/Steam',
      '$home/.var/app/com.valvesoftware.Steam/.local/share/Steam',
      '$home/snap/steam/common/.local/share/Steam',
    ],
  ];
  // Several of them are usually links to one folder.
  return {for (final place in places) ?_realFolder(place)};
}

/// The folder as running programs name it. Null if it is not there.
String? _realFolder(String path) {
  try {
    return Directory(path).resolveSymbolicLinksSync();
  } on FileSystemException {
    return null;
  }
}

/// A game by its number at Steam.
typedef SteamGame = ({int number, String name});

/// The games that Steam says it installed, by name. Reads only its files on this computer.
/// Slow enough to run outside the main isolate.
List<SteamGame> findSteamGames() => steamGamesIn(_steamFolders());

/// The games of the Steam in each of [folders].
@visibleForTesting
List<SteamGame> steamGamesIn(Iterable<String> folders) {
  final names = {
    for (final folder in folders)
      for (final game in gamesOfSteam(folder))
        if (game.steamApp case final number? when number > 0) number: game.name,
  };
  return [
    for (final MapEntry(key: number, value: name) in names.entries)
      (number: number, name: name),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// These come with Steam or run beside games, and are no games.
const _notGames = {
  '228980', // Steamworks Common Redistributables
  '250820', // SteamVR
  '431960', // Wallpaper Engine
};
final _steamTool = RegExp(r'^(Proton\b|Steam Linux Runtime\b|Steamworks\b)');

/// The games in every library of the Steam in [steam].
@visibleForTesting
List<Game> gamesOfSteam(String steam) {
  // The list names this one too, perhaps written in another way.
  final libraries = {?_realFolder(steam)};
  final list = _read(File('$steam/steamapps/libraryfolders.vdf'));
  for (final path in _valuesOf('path', list ?? '')) {
    if (_realFolder(path) case final folder?) libraries.add(folder);
  }
  return [
    for (final library in libraries)
      for (final file in _files('$library/steamapps'))
        if (file.path.endsWith('.acf')) ?_steamGame(library, _read(file) ?? ''),
  ];
}

Game? _steamGame(String library, String about) {
  String? first(String key) => _valuesOf(key, about).firstOrNull;
  final name = tidyLine(first('name'));
  final folder = first('installdir');
  final app = first('appid');
  if (name == null ||
      folder == null ||
      !_isPlainName(folder) ||
      _notGames.contains(app) ||
      _steamTool.hasMatch(name)) {
    return null;
  }
  final there = _realFolder('$library/steamapps/common/$folder');
  return there == null
      ? null
      : Game.inFolder(name, there, steamApp: int.tryParse(app ?? ''));
}

/// Whether it names something right inside a folder. Anything else could make a whole disk
/// count as one game.
bool _isPlainName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains(RegExp(r'[/\\]'));

final _pair = RegExp(r'"((?:[^"\\]|\\.)*)"[ \t]+"((?:[^"\\]|\\.)*)"');
final _escaped = RegExp(r'\\(.)');

/// Every value called [key] in a file of Steam's, which has lines like `"name" "Dota 2"`.
Iterable<String> _valuesOf(String key, String text) => _pair
    .allMatches(text)
    .where((pair) => pair[1]!.toLowerCase() == key)
    .map((pair) => pair[2]!.replaceAllMapped(_escaped, (match) => match[1]!));

/// The games that the Epic launcher describes in [folder], one in each file.
@visibleForTesting
List<Game> gamesOfEpic(String folder) => [
  for (final file in _files(folder))
    if (file.path.endsWith('.item')) ?_epicGame(_read(file) ?? ''),
];

Game? _epicGame(String about) {
  final Object? json;
  try {
    json = jsonDecode(about);
  } on FormatException {
    return null;
  }
  if (json case {
    'DisplayName': final String display,
    'InstallLocation': final String place,
  }) {
    final kinds = json['AppCategories'];
    if (kinds is List && !kinds.contains('games')) return null;
    final name = tidyLine(display);
    final there = _realFolder(place);
    // The top of a disk is no game.
    if (name == null ||
        there == null ||
        Directory(there).parent.path == there) {
      return null;
    }
    return Game.inFolder(name, there);
  }
  return null;
}

/// More than any of these files has.
const _mostBytes = 1024 * 1024;

String? _read(File file) {
  try {
    if (file.lengthSync() > _mostBytes) return null;
    return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
  } on FileSystemException {
    return null;
  }
}

List<File> _files(String folder) {
  try {
    return Directory(folder).listSync().whereType<File>().toList();
  } on FileSystemException {
    return const [];
  }
}
