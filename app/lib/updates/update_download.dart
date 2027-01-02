import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'release.dart';
import 'update_file.dart';
import 'windows_hold.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;
}

/// Answers whether one of the keys that came with the app signed [list]. The keys for
/// test versions count for nothing else, and the others not for test versions.
typedef SignatureCheck = Future<bool> Function({
  required Uint8List list,
  required String signature,
  required bool isTest,
});

/// A downloaded file that passed every check.
///
/// It stays open, so that nothing can swap it before it is used.
class CheckedUpdate {
  CheckedUpdate._(
    this.version,
    this.file,
    this._open,
    this._hold,
    this._folder,
  );

  final AppVersion version;
  final File file;
  final RandomAccessFile _open;
  final WindowsHold? _hold;
  final Directory _folder;

  /// Reads the very file that was checked, even if its name now leads elsewhere.
  Stream<List<int>> read() async* {
    await _open.setPosition(0);
    while (true) {
      final chunk = await _open.read(UpdateDownload._chunk);
      if (chunk.isEmpty) return;
      yield chunk;
    }
  }

  Future<void> delete() async {
    await _open.close();
    _hold?.close();
    await _folder.delete(recursive: true);
  }
}

/// Finds and fetches the newest release that is really ours, as decision 0006
/// describes.
class UpdateDownload {
  UpdateDownload({
    required this.system,
    required this.isSigned,
    required this.folder,
    Uri? downloads,
    this.stall = const Duration(seconds: 30),
  }) : _downloads =
           downloads ??
           Uri.parse('https://github.com/Sinoffate/null9/releases/download/'),
       _hosts = downloads == null
           ? const {
               'github.com',
               'release-assets.githubusercontent.com',
               'objects.githubusercontent.com',
             }
           : {downloads.host},
       _scheme = downloads?.scheme ?? 'https';

  static const _chunk = 64 * 1024;
  static const _maxList = 64 * 1024;
  static const _maxRedirects = 3;
  static const _prefix = 'null9-update-';
  static const _noConnection = UpdateException(
    'The download stopped. Check your connection and try again.',
  );

  final UpdateSystem system;
  final SignatureCheck isSigned;

  /// The app's own folder for things it can make again.
  final Future<Directory> Function() folder;

  /// How long to wait for an answer or for more of a file.
  final Duration stall;

  // Only tests change these.
  final Uri _downloads;
  final Set<String> _hosts;
  final String _scheme;

  /// Deletes what an earlier start of the app left behind.
  Future<void> cleanUp() async {
    try {
      await for (final entry in (await folder()).list()) {
        if (entry is Directory &&
            entry.uri.pathSegments.reversed
                .firstWhere((part) => part.isNotEmpty)
                .startsWith(_prefix)) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException {
      // It is tried again at the next start.
    }
  }

  /// Fetches the newest of [releases] that is newer than [installed] and signed
  /// with a key this app knows. An app that missed the release which replaced a
  /// key finds that release first, and can go on from there.
  ///
  /// With [backTo], for someone who leaves the test versions, stable versions from that
  /// one on count too, even if [installed] is newer.
  Future<CheckedUpdate> fetch(
    List<AppVersion> releases, {
    required AppVersion installed,
    AppVersion? backTo,
    void Function(double part)? onProgress,
  }) async {
    final newer = [
      for (final version in releases)
        if (version.compareTo(installed) > 0 ||
            backTo != null &&
                installed.isTest &&
                !version.isTest &&
                version.compareTo(backTo) >= 0)
          version,
    ]..sort((a, b) => b.compareTo(a));
    if (newer.isEmpty) {
      throw const UpdateException('No newer version is out.');
    }
    final client = HttpClient()
      ..userAgent = 'Null9'
      // The size that counts is the one of the file itself.
      ..autoUncompress = false
      ..connectionTimeout = stall;
    try {
      for (final version in newer) {
        final file = await _signedFile(client, version);
        if (file != null) return await _fetchFile(client, file, onProgress);
      }
    } on FileSystemException {
      throw const UpdateException(
        'The update could not be saved. Is there enough free space?',
      );
    } on UpdateException {
      rethrow;
    } on Exception catch (error) {
      debugPrint('Update download: ${error.runtimeType}');
      throw _noConnection;
    } finally {
      client.close(force: true);
    }
    throw const UpdateException(
      'None of the newer versions has a signature that this app knows, so '
      'nothing was installed.',
    );
  }

  /// Null if [version] has no list that this app can trust.
  Future<UpdateFile?> _signedFile(HttpClient client, AppVersion version) async {
    final list = await _small(client, version, 'null9-update.json');
    final signature = await _small(
      client,
      version,
      'null9-update.json.minisig',
    );
    if (list == null || signature == null) return null;
    try {
      if (!await isSigned(
        list: list,
        signature: utf8.decode(signature),
        isTest: version.isTest,
      )) {
        return null;
      }
      return UpdateFile.parse(
        utf8.decode(list),
        version: version,
        system: system,
      );
    } on FormatException {
      return null;
    }
  }

  Future<Uint8List?> _small(
    HttpClient client,
    AppVersion version,
    String name,
  ) async {
    final response = await _get(client, version, name);
    if (response == null) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(stall)) {
      bytes.add(chunk);
      if (bytes.length > _maxList) return null;
    }
    return bytes.takeBytes();
  }

  /// Null if the release does not have the file.
  Future<HttpClientResponse?> _get(
    HttpClient client,
    AppVersion version,
    String name,
  ) async {
    var url = _downloads.resolve('$version/$name');
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (url.scheme != _scheme || !_hosts.contains(url.host)) {
        throw const HttpException('Sent to an unknown address');
      }
      final request = await client.getUrl(url).timeout(stall);
      request.followRedirects = false;
      final response = await request.close().timeout(stall);
      if (response.statusCode == HttpStatus.ok) return response;
      if (response.statusCode == HttpStatus.notFound) return null;
      final next = response.headers.value(HttpHeaders.locationHeader);
      if (response.statusCode ~/ 100 != 3 || next == null) {
        throw HttpException('Status ${response.statusCode}');
      }
      await response.drain<void>().timeout(stall);
      url = url.resolve(next);
    }
    throw const HttpException('Sent on too many times');
  }

  Future<CheckedUpdate> _fetchFile(
    HttpClient client,
    UpdateFile wanted,
    void Function(double part)? onProgress,
  ) async {
    final response = await _get(client, wanted.version, wanted.system.fileName);
    if (response == null) throw _noConnection;
    // On Linux and Android, only this user can open a folder made this way. On
    // Windows, it lies in the user's own profile.
    final home = await folder();
    await home.create(recursive: true);
    final private = await home.createTemp(_prefix);
    RandomAccessFile? open;
    WindowsHold? hold;
    try {
      final file = File('${private.path}/${wanted.system.fileName}');
      await _save(response, file, wanted.size, onProgress);
      // Before the check, because the installer is started by its name.
      if (Platform.isWindows) hold = WindowsHold(file.path);
      open = await file.open();
      final update = CheckedUpdate._(wanted.version, file, open, hold, private);
      final hash = await sha256.bind(update.read()).first;
      if (await open.length() != wanted.size || '$hash' != wanted.sha256) {
        throw const UpdateException(
          'The downloaded file is not the one that was signed, so it was '
          'deleted. Nothing was installed.',
        );
      }
      return update;
    } on Object {
      await open?.close();
      hold?.close();
      await private.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> _save(
    Stream<List<int>> from,
    File file,
    int size,
    void Function(double part)? onProgress,
  ) async {
    final to = await file.open(mode: FileMode.writeOnly);
    try {
      var saved = 0;
      await for (final chunk in from.timeout(stall)) {
        saved += chunk.length;
        // The checks afterwards would find it too, but only once it is all here.
        if (saved > size) break;
        await to.writeFrom(chunk);
        onProgress?.call(saved / size);
      }
      await to.flush();
    } finally {
      await to.close();
    }
  }
}
