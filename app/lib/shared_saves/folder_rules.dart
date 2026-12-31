import 'dart:io';

import 'package:path/path.dart' as p;

import 'windows_folders.dart';

/// The folder next to a world that keeps what was in it before.
const asideName = 'Put aside by Null9';

/// Which folders a world may be in. Everything in it goes to the server when someone gives it
/// back, and is put aside when they take it.
class FolderRules {
  FolderRules._(
    this._paths, {
    this._homes = const [],
    this._whole = const [],
    this._closed = const [],
  });

  /// The rules for the computer that the app runs on. [own] are the folders where Null9 keeps
  /// what it knows.
  factory FolderRules.ofThisComputer({required List<String> own}) {
    final environment = Platform.environment;
    if (Platform.isWindows) {
      return FolderRules.windows(
        environment: environment,
        own: own,
        named: windowsFolders(),
        real: _realPlace,
      );
    }
    // Phones have no folders of games to pick.
    if (!Platform.isLinux) return FolderRules._(p.context);
    return FolderRules.linux(
      environment: environment,
      own: own,
      drives: mountsIn(_textOf('/proc/self/mounts')),
      named: _namedFolders(environment),
      real: _realPlace,
    );
  }

  /// [drives] are the places where a drive begins. [named] are the folders for documents and so
  /// on, which desktops translate. [real] follows the links in a path. Each folder counts by
  /// both names, because [allows] is asked about both.
  factory FolderRules.linux({
    required Map<String, String> environment,
    List<String> own = const [],
    List<String> drives = const [],
    List<String> named = const [],
    String Function(String path) real = _same,
  }) {
    final paths = p.Context(style: p.Style.posix, current: '/');
    final home = environment['HOME'] ?? '';
    if (!paths.isAbsolute(home)) return FolderRules._(paths);
    final homes = {home, real(home)};
    return FolderRules._(
      paths,
      homes: [...homes],
      whole: _both(real, [
        '/home',
        '/media',
        '/mnt',
        '/opt',
        '/run/media',
        '/srv',
        '/tmp',
        ...drives,
        ...named,
        for (final name in [
          ..._everywhere,
          '.cache',
          '.config',
          '.local/share',
          '.local/state',
          '.var/app',
          'Public',
          'Templates',
        ])
          for (final home in homes) paths.join(home, name),
      ]),
      closed: _both(real, [
        '/bin',
        '/boot',
        '/dev',
        '/etc',
        '/lib',
        '/lib32',
        '/lib64',
        '/proc',
        '/root',
        '/run',
        '/sbin',
        '/sys',
        '/usr',
        '/var',
        ...own,
        for (final name in [
          ..._keys,
          // What starts by itself, or instead of another program.
          '.config/autostart',
          '.config/systemd',
          '.local/bin',
          '.config/BraveSoftware',
          '.config/chromium',
          '.config/google-chrome',
          '.config/microsoft-edge',
          '.local/share/keyrings',
          '.mozilla',
          '.password-store',
          '.pki',
          '.thunderbird',
        ])
          for (final home in homes) paths.join(home, name),
      ]),
    );
  }

  /// The same for Windows. [named] says where the folders for documents and so on are.
  factory FolderRules.windows({
    required Map<String, String> environment,
    List<String> own = const [],
    List<String> named = const [],
    String Function(String path) real = _same,
  }) {
    final paths = p.Context(style: p.Style.windows, current: r'C:\');
    final home = environment['USERPROFILE'] ?? '';
    if (!paths.isAbsolute(home)) return FolderRules._(paths);
    final homes = {home, real(home)};
    // Its backup moves Documents and others into it.
    final clouds = {
      for (final name in ['OneDrive', 'OneDriveConsumer', 'OneDriveCommercial'])
        ?environment[name],
      for (final home in homes) paths.join(home, 'OneDrive'),
    };
    return FolderRules._(
      paths,
      homes: [...homes],
      whole: _both(real, [
        ...named,
        for (final cloud in clouds) ...[
          cloud,
          for (final name in _everywhere) paths.join(cloud, name),
        ],
        // Older games keep their saves inside these.
        for (final name in [
          'ProgramFiles',
          'ProgramFiles(x86)',
          'ProgramData',
          'PUBLIC',
          'APPDATA',
          'LOCALAPPDATA',
        ])
          ?environment[name],
        for (final name in [
          ..._everywhere,
          r'AppData\Local',
          r'AppData\LocalLow',
          r'AppData\Roaming',
          'Contacts',
          'Favorites',
          'Links',
          'Saved Games',
        ])
          for (final home in homes) paths.join(home, name),
      ]),
      closed: _both(real, [
        environment['SystemRoot'] ?? r'C:\Windows',
        ...own,
        for (final name in [
          ..._keys,
          r'AppData\Local\BraveSoftware',
          r'AppData\Local\Google',
          r'AppData\Local\Microsoft',
          r'AppData\Roaming\Microsoft',
          r'AppData\Roaming\Mozilla',
        ])
          for (final home in homes) paths.join(home, name),
      ]),
    );
  }

  static const _everywhere = [
    'Desktop',
    'Documents',
    'Downloads',
    'Music',
    'Pictures',
    'Videos',
  ];
  static const _keys = ['.aws', '.azure', '.docker', '.gnupg', '.kube', '.ssh'];

  final p.Context _paths;

  /// By every name that is known. Empty where no folder can be used.
  final List<String> _homes;

  /// May not be picked, but folders inside may.
  final List<String> _whole;

  /// May not be picked, and nothing inside either.
  final List<String> _closed;

  /// Whether a world may be in [folder]. A folder that holds one of the others counts as that
  /// one too. Ask again for the place where the links in it lead.
  bool allows(String folder) {
    if (_homes.isEmpty ||
        !_paths.isAbsolute(folder) ||
        _paths.isRootRelative(folder) ||
        // Windows' other names for drives and devices.
        folder.startsWith(RegExp(r'[\\/]{2}[?.][\\/]'))) {
      return false;
    }
    final path = _paths.normalize(folder);
    if (_paths.equals(path, _paths.rootPrefix(path)) ||
        _paths.split(path).any((part) => _paths.equals(part, asideName))) {
      return false;
    }
    bool holds(String outer, String inner) =>
        _paths.equals(outer, inner) || _paths.isWithin(outer, inner);
    if ([..._homes, ..._whole, ..._closed].any((other) => holds(path, other))) {
      return false;
    }
    return !_closed.any(
      (other) =>
          holds(other, path) &&
          // Some systems have the home folders in /var.
          !_homes.any((home) => holds(other, home) && holds(home, path)) &&
          !(other == '/run' && holds('/run/media', path)),
    );
  }

  static String _same(String path) => path;

  static List<String> _both(
    String Function(String path) real,
    List<String> folders,
  ) => [
    ...{
      for (final folder in folders) ...[folder, real(folder)],
    },
  ];

  /// The path itself if nothing is there.
  static String _realPlace(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return path;
    }
  }

  static String _textOf(String path) {
    try {
      return File(path).readAsStringSync();
    } on Exception {
      return '';
    }
  }

  static List<String> _namedFolders(Map<String, String> environment) {
    final home = environment['HOME'] ?? '';
    final settings = switch (environment['XDG_CONFIG_HOME']) {
      final folder? when folder.isNotEmpty => folder,
      _ => p.join(home, '.config'),
    };
    final line = RegExp(r'^\s*XDG_\w+_DIR="(.+)"\s*$', multiLine: true);
    return [
      for (final found in line.allMatches(
        _textOf(p.join(settings, 'user-dirs.dirs')),
      ))
        found[1]!.replaceFirst(RegExp(r'^\$HOME(?=/|$)'), home),
    ];
  }
}

/// Where the drives begin that Linux lists in `/proc/self/mounts`.
List<String> mountsIn(String list) => [
  for (final line in list.split('\n'))
    if (line.split(' ') case [_, final place, _, ...])
      // Spaces and a few others are written as their number.
      place.replaceAllMapped(
        RegExp(r'\\([0-7]{3})'),
        (found) => String.fromCharCode(int.parse(found[1]!, radix: 8)),
      ),
];
