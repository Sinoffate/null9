import 'dart:convert';

import 'release.dart';

/// Which of a release's files a computer or phone needs. The names are fixed
/// here, so that a list can't lead to another file.
enum UpdateSystem {
  windows('windows-x64', 'null9-windows-x64.exe'),
  linux('linux-x64', 'null9-linux-x64.tar.gz'),

  /// The same archive, packed smaller. Not every computer can unpack it.
  linuxXz('linux-x64-xz', 'null9-linux-x64.tar.xz', orElse: linux),
  android('android', 'null9-android.apk'),

  /// The same app with only what the processor of most phones needs.
  androidArm64('android-arm64', 'null9-android-arm64.apk', orElse: android);

  const UpdateSystem(this.id, this.fileName, {this.orElse});

  final String id;
  final String fileName;

  /// What to take from a list without a file for this one. The first releases had no small
  /// files.
  final UpdateSystem? orElse;

  bool get isAndroid => this == android || this == androidArm64;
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
  ///
  /// [UpdateSystem.orElse] counts only if the list does not name [system] at all. If its entry
  /// is wrong, or its file later turns out to be, nothing takes its place.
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
      final isNamed = files.any(
        (file) => file is Map && file['system'] == system.id,
      );
      if (system.orElse case final other? when !isNamed) {
        return UpdateFile.parse(list, version: version, system: other);
      }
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
