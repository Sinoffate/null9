import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'release.dart';
import 'update_download.dart';
import 'update_file.dart';

/// Puts a checked update in place of the running version.
abstract interface class UpdateInstaller {
  UpdateSystem get system;

  /// Installs [update]. The app closes right after. False if the person said no.
  Future<bool> install(CheckedUpdate update);
}

const _failed = UpdateException(
  'The update could not be installed. The version you have still works.',
);

/// Installs beside the running version, in the person's own folder, with the
/// script that comes in the archive.
class LinuxInstaller implements UpdateInstaller {
  LinuxInstaller._(this._base, this._running, this._environment);

  /// Null if the app was not installed by that script. Then whatever installed
  /// it, such as the system's package tool, has to update it too.
  static LinuxInstaller? find(
    AppVersion installed, {
    String? executable,
    Map<String, String>? environment,
  }) {
    final variables = environment ?? Platform.environment;
    final home = variables['HOME'];
    if (home == null) return null;
    final data = variables['XDG_DATA_HOME'] ?? '';
    final base = '${data.isEmpty ? '$home/.local/share' : data}/null9';
    try {
      final real = File(executable ?? Platform.resolvedExecutable)
          .resolveSymbolicLinksSync();
      final ours = Directory(base).resolveSymbolicLinksSync();
      return real == '$ours/$installed/null9'
          ? LinuxInstaller._(ours, installed, environment)
          : null;
    } on FileSystemException {
      return null;
    }
  }

  final String _base;
  final AppVersion _running;

  /// Only tests set this. Otherwise the script gets the app's own.
  final Map<String, String>? _environment;

  @override
  UpdateSystem get system => UpdateSystem.linux;

  @override
  Future<bool> install(CheckedUpdate update) async {
    final unpacked = await Directory(_base).createTemp('update.');
    try {
      final tar = await Process.start('tar', [
        '-xzf',
        '-',
        '-C',
        unpacked.path,
      ]);
      // Neither is read, and a full pipe would stop it.
      final quiet = [tar.stdout.drain<void>(), tar.stderr.drain<void>()];
      try {
        await tar.stdin.addStream(update.read());
        await tar.stdin.close();
      } on IOException {
        // It stopped early, and its exit code says so.
      }
      await quiet.wait;
      if (await tar.exitCode != 0) throw _failed;
      final script = await Process.run('sh', [
        '${unpacked.path}/null9/install.sh',
      ], environment: _environment);
      if (script.exitCode != 0) {
        // It says which system libraries are missing.
        final reason = '${script.stderr}'.trim();
        throw reason.isEmpty ? _failed : UpdateException(reason);
      }
    } on IOException {
      throw _failed;
    } finally {
      await unpacked.delete(recursive: true);
    }
    await _deleteOld(update.version);
    await start('$_base/current/null9');
    return true;
  }

  /// Starts the new version on its own, so that it goes on after this one.
  Future<void> start(String path) =>
      Process.start(path, const [], mode: ProcessStartMode.detached);

  /// Keeps the new version and the running one, to go back to by hand.
  Future<void> _deleteOld(AppVersion fresh) async {
    try {
      await for (final entry in Directory(_base).list(followLinks: false)) {
        final version = AppVersion.tryParse(entry.path.split('/').last);
        if (entry is Directory &&
            version != null &&
            version != fresh &&
            version != _running) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException {
      // They only take up space.
    }
  }
}

/// Starts the installer, which closes what is left of this version, replaces it
/// and starts the new one.
class WindowsInstaller implements UpdateInstaller {
  WindowsInstaller._();

  /// Null if the app is not where that installer puts it.
  static WindowsInstaller? find({
    String? executable,
    Map<String, String>? environment,
  }) {
    final data = (environment ?? Platform.environment)['LOCALAPPDATA'];
    if (data == null || data.isEmpty) return null;
    final running = executable ?? Platform.resolvedExecutable;
    // Windows takes capital and small letters for the same.
    return running.toLowerCase() ==
            '$data\\Programs\\Null9\\null9.exe'.toLowerCase()
        ? WindowsInstaller._()
        : null;
  }

  @override
  UpdateSystem get system => UpdateSystem.windows;

  @override
  Future<bool> install(CheckedUpdate update) async {
    try {
      // Nothing can change the file until this app closes, so this starts the
      // one that was checked.
      await Process.start(update.file.path, const [
        '/VERYSILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/RELAUNCH=1',
      ], mode: ProcessStartMode.detached);
      return true;
    } on ProcessException catch (error) {
      debugPrint('Update install: Windows error ${error.errorCode}');
      throw _failed;
    }
  }
}

/// Hands the update to Android, which asks the person and refuses a file that is
/// signed with another key than this version.
class AndroidInstaller implements UpdateInstaller {
  const AndroidInstaller();

  static const _channel = MethodChannel('null9/updates');

  @override
  UpdateSystem get system => UpdateSystem.android;

  @override
  Future<bool> install(CheckedUpdate update) async {
    try {
      // No other app can reach the folder that the file is in.
      return await _channel.invokeMethod<bool>('install', update.file.path) ??
          false;
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'storage' => const UpdateException(
          'There is not enough free space to install the update.',
        ),
        'conflict' => const UpdateException(
          'Android refused the update, because it is signed with another key '
          'than the version you have. If you have a test version, remove it '
          'and install the new one.',
        ),
        _ => _failed,
      };
    }
  }
}
