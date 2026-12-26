import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Lets the person keep a file on their device.
abstract interface class FileSaver {
  /// Asks for a place, then has [download] fill the file. Answers whether the person
  /// picked one. Throws a [FileSystemException] when it can't be written there.
  Future<bool> save(String name, Future<void> Function(File file) download);
}

/// Uses the system's own file windows.
class SystemFileSaver implements FileSaver {
  const SystemFileSaver();

  /// Our own code, in MainActivity.kt: the library has no window for this on Android.
  static const _android = MethodChannel('null9/files');

  @override
  Future<bool> save(String name, Future<void> Function(File file) download) {
    final safe = safeFileName(name);
    return Platform.isAndroid
        ? _onAndroid(safe, download)
        : _onDesktop(safe, download);
  }

  Future<bool> _onDesktop(
    String name,
    Future<void> Function(File file) download,
  ) async {
    final place = await getSaveLocation(suggestedName: name);
    if (place == null) return false;
    await saveTo(place.path, download);
    return true;
  }

  Future<bool> _onAndroid(
    String name,
    Future<void> Function(File file) download,
  ) async {
    final String? place;
    try {
      place = await _android.invokeMethod<String>('create', name);
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'No place to save');
    }
    if (place == null) return false;
    final folder = await (await getTemporaryDirectory()).createTemp('save');
    var isSaved = false;
    try {
      final file = File('${folder.path}/file');
      await download(file);
      await _android.invokeMethod<void>('fill', [place, file.path]);
      isSaved = true;
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'Could not save');
    } finally {
      if (!isSaved) {
        await _android.invokeMethod<void>('remove', place).onError((_, _) {});
      }
      await folder.delete(recursive: true).then((_) {}, onError: (_) {});
    }
    return true;
  }
}

/// A name to offer for a file, made from what a server calls it. A server that was
/// changed could send one that points to another folder, or that looks like another
/// kind of file.
String safeFileName(String name) {
  final last = name.split(RegExp(r'[/\\]')).last;
  final safe = last.replaceAll(
    // Control characters, those that turn text around, and what Windows gives a
    // meaning to.
    RegExp(
      r'[\x00-\x1F\x7F-\x9F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069'
      r'%:*?"<>|]',
    ),
    '_',
  );
  return RegExp(r'^[. ]*$').hasMatch(safe) ? 'file' : safe;
}

/// Fills the file at [path] only once all of the download has arrived, so that a file
/// that was there before is never left half replaced.
Future<void> saveTo(
  String path,
  Future<void> Function(File file) download,
) async {
  // Never write over a file that the person did not pick.
  final part = File('$path.${DateTime.now().microsecondsSinceEpoch}.part');
  await part.create(exclusive: true);
  try {
    await download(part);
    // Before it gets its name, so that it is never there without the mark.
    if (Platform.isWindows) await _markAsFromElsewhere(part.path);
    await part.rename(path);
  } on Object {
    if (await part.exists()) await part.delete();
    rethrow;
  }
}

/// Makes Windows ask before it runs a program that came from someone else, as it does
/// for files from a browser.
Future<void> _markAsFromElsewhere(String path) async {
  try {
    await File('$path:Zone.Identifier')
        .writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n');
  } on FileSystemException {
    // Some disks can't hold the mark.
  }
}
