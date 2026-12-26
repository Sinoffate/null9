import 'dart:convert';

import 'release.dart';

/// Which of a release's files a computer or phone needs. The names are fixed
/// here, so that a list can't lead to another file.
enum UpdateSystem {
  windows('windows-x64', 'null9-windows-x64.exe'),
  linux('linux-x64', 'null9-linux-x64.tar.gz'),
  android('android', 'null9-android.apk');

  const UpdateSystem(this.id, this.fileName);

  final String id;
  final String fileName;
}

/// What a signed list says about the file for one system.
class UpdateFile {
  const UpdateFile({
    required this.version,
    required this.system,
    required this.size,
    required this.sha256,
  });

  /// Reads a list whose signature was already checked. Throws a
  /// [FormatException] unless it is for [version] and has a file for [system].
  factory UpdateFile.parse(
    String list, {
    required AppVersion version,
    required UpdateSystem system,
  }) {
    final json = jsonDecode(list);
    // Without this, an older signed list could pass for a newer release.
    if (json
        case {
          'format': 1,
          'version': final String signed,
          'files': final List<Object?> files,
        }
        when AppVersion.tryParse(signed) == version) {
      for (final file in files) {
        if (file
            case {
              'system': final String id,
              'name': final String name,
              'size': final int size,
              'sha256': final String sha256,
            }
            when id == system.id && name == system.fileName) {
          if (size <= 0 || size > _maxSize || !_hash.hasMatch(sha256)) break;
          return UpdateFile(
            version: version,
            system: system,
            size: size,
            sha256: sha256,
          );
        }
      }
    }
    throw const FormatException('Not a list for this release and system');
  }

  static const _maxSize = 1024 * 1024 * 1024;
  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  final AppVersion version;
  final UpdateSystem system;
  final int size;

  /// In small letters.
  final String sha256;
}
