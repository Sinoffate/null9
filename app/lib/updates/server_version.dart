import '../api/models.dart';
import 'release.dart';

/// The version that a server runs. Only the people who run it can ask for it.
class ServerVersion {
  const ServerVersion(this.number, {required this.isReleased});

  factory ServerVersion.fromJson(Json json) {
    final number = AppVersion.tryParse(json['version'] as String);
    if (number == null) throw const FormatException('Not a version');
    return ServerVersion(number, isReleased: json['released'] as bool);
  }

  final AppVersion number;

  /// False for a build from before the release of [number], such as a test build.
  final bool isReleased;

  /// What came out after it, newest first and each version once.
  List<Release> newerIn(Iterable<Release> releases) {
    final newer = {
      for (final release in releases)
        if (isOlderThan(release.version)) release.version: release,
    };
    return newer.values.toList()
      ..sort((a, b) => b.version.compareTo(a.version));
  }

  bool isOlderThan(AppVersion release) {
    final order = number.compareTo(release);
    return order < 0 || order == 0 && !isReleased;
  }
}
