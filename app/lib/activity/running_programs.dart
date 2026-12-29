import 'dart:convert';
import 'dart:io';

import 'installed_games.dart';
import 'windows_system.dart';

/// The path of every program that this person runs, by process number. Slow enough to run
/// outside the main isolate.
///
/// It looks at nothing else of a program: not at its memory, windows or keys.
Map<int, String> findRunningPrograms() => switch (Platform.operatingSystem) {
  'windows' => windowsPrograms(),
  'linux' => linuxPrograms(),
  _ => const {},
};

Map<int, String> linuxPrograms([String proc = '/proc']) {
  final programs = <int, String>{};
  final List<FileSystemEntity> entries;
  try {
    entries = Directory(proc).listSync(followLinks: false);
  } on FileSystemException {
    return programs;
  }
  for (final entry in entries) {
    final id = int.tryParse(
      entry.path.substring(entry.path.lastIndexOf('/') + 1),
    );
    if (id == null) continue;
    try {
      final path = Link('${entry.path}/exe').targetSync();
      programs[id] = _isWine(path) ? _windowsProgram(entry.path) ?? path : path;
    } on FileSystemException {
      // It ended, or belongs to someone else.
    }
  }
  return programs;
}

/// Wine and Proton run every Windows game with a program of their own.
bool _isWine(String path) =>
    path.substring(path.lastIndexOf('/') + 1).startsWith('wine');

/// The game that a process of Wine runs, where Linux has it. Only Wine's drive Z is the
/// whole computer.
String? _windowsProgram(String process) {
  final line = File('$process/cmdline').readAsBytesSync();
  final end = line.indexOf(0);
  final program = utf8.decode(
    end < 0 ? line : line.sublist(0, end),
    allowMalformed: true,
  );
  if (program.startsWith('/')) return program;
  return program.toLowerCase().startsWith(r'z:\')
      ? program.substring(2).replaceAll(r'\', '/')
      : null;
}

/// The game that the program at [path] belongs to, or null. A program that the person added
/// comes before the folder it is in.
Game? gameAt(String path, Iterable<Game> games, {bool? onWindows}) {
  final isWindows = onWindows ?? Platform.isWindows;
  String plain(String path) =>
      isWindows ? path.replaceAll('/', r'\').toLowerCase() : path;
  final separator = isWindows ? r'\' : '/';
  final program = plain(path);
  Game? inFolder;
  for (final game in games) {
    if (game.program case final own? when plain(own) == program) return game;
    if (game.folder case final folder?
        when program.startsWith('${plain(folder)}$separator')) {
      inFolder ??= game;
    }
  }
  return inFolder;
}
