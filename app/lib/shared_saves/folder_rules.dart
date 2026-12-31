import 'dart:io';

import 'package:path/path.dart' as p;

/// The folder next to a world that keeps what was in it before.
const asideName = 'Put aside by Null9';

/// Which folders a world may be in. Everything in it goes to the server when someone gives it
/// back, and is put aside when they take it.
class FolderRules {
  FolderRules._(
    this._paths, {
    this._home,
    this._whole = const [],
    this._closed = const [],
  });

  /// The rules for the computer that the app runs on. [own] are the folders where Null9 keeps
  /// what it knows.
  factory FolderRules.ofThisComputer({required List<String> own}) {
    final environment = Platform.environment;
    if (Platform.isWindows) {
      return FolderRules.windows(environment: environment, own: own);
    }
    // Phones have no folders of games to pick.
    if (!Platform.isLinux) return FolderRules._(p.context);
    return FolderRules.linux(
      environment: environment,
      own: own,
      drives: mountsIn(_textOf('/proc/self/mounts')),
      named: _namedFolders(environment),
    );
  }

  /// [drives] are the places where a drive begins. [named] are the folders for documents and so
  /// on, which desktops translate.
  factory FolderRules.linux({
    required Map<String, String> environment,
    List<String> own = const [],
    List<String> drives = const [],
    List<String> named = const [],
  }) {
    final paths = p.Context(style: p.Style.posix, current: '/');
    final home = environment['HOME'] ?? '';
    if (!paths.isAbsolute(home)) return FolderRules._(paths);
    return FolderRules._(
      paths,
      home: home,
      whole: [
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
          paths.join(home, name),
      ],
      closed: [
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
          '.local/share/keyrings',
          '.mozilla',
          '.password-store',
          '.pki',
          '.thunderbird',
        ])
          paths.join(home, name),
      ],
    );
  }

  factory FolderRules.windows({
    required Map<String, String> environment,
    List<String> own = const [],
  }) {
    final paths = p.Context(style: p.Style.windows, current: r'C:\');
    final home = environment['USERPROFILE'] ?? '';
    if (!paths.isAbsolute(home)) return FolderRules._(paths);
    return FolderRules._(
      paths,
      home: home,
      whole: [
        // Older games keep their saves inside these.
        for (final name in [
          'ProgramFiles',
          'ProgramFiles(x86)',
          'ProgramData',
          'PUBLIC',
          'OneDrive',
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
          'OneDrive',
          'Saved Games',
        ])
          paths.join(home, name),
      ],
      closed: [
        environment['SystemRoot'] ?? r'C:\Windows',
        ...own,
        for (final name in [
          ..._keys,
          r'AppData\Local\Microsoft',
          r'AppData\Roaming\Microsoft',
          r'AppData\Roaming\Mozilla',
        ])
          paths.join(home, name),
      ],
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

  /// Null where no folder can be used.
  final String? _home;

  /// May not be picked, but folders inside may.
  final List<String> _whole;

  /// May not be picked, and nothing inside either.
  final List<String> _closed;

  /// Whether a world may be in [folder]. A folder that holds one of the others counts as that
  /// one too. Ask again for the place where the links in it lead.
  bool allows(String folder) {
    final home = _home;
    if (home == null ||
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
    if ([home, ..._whole, ..._closed].any((other) => holds(path, other))) {
      return false;
    }
    return !_closed.any(
      (other) =>
          holds(other, path) &&
          // Some systems have the home folders in /var.
          !(holds(other, home) && holds(home, path)) &&
          !(other == '/run' && holds('/run/media', path)),
    );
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
