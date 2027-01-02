import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../recording/recording_files.dart';

/// Where copies of channels go on this device.
abstract interface class CopyPlaces {
  /// Null where copies can't be saved yet.
  static CopyPlaces? forThisSystem() => switch (defaultTargetPlatform) {
    // It gives a browser one page at a time, without the pictures and pages beside it.
    TargetPlatform.android => null,
    _ => const SystemCopyPlaces(),
  };

  /// The folder for documents. Null if this system names none.
  Future<String?> usualFolder();

  /// Null if the person picks none.
  Future<String?> pickFolder();

  /// The bytes that are free there, or null if nobody knows.
  int? freeSpace(String folder);

  /// Where the app keeps how far each copy is.
  Future<Directory> stateFolder();

  /// Shows a folder in the window that the system has for them.
  Future<void> openFolder(String folder);
}

class SystemCopyPlaces implements CopyPlaces {
  const SystemCopyPlaces();

  @override
  Future<String?> usualFolder() async {
    try {
      return (await getApplicationDocumentsDirectory()).path;
    } on MissingPlatformDirectoryException {
      return null;
    }
  }

  @override
  Future<String?> pickFolder() => getDirectoryPath();

  @override
  int? freeSpace(String folder) =>
      const SystemRecordingFiles().freeSpace(folder);

  @override
  Future<Directory> stateFolder() async => Directory(
    p.join((await getApplicationSupportDirectory()).path, 'channel-copies'),
  ).create(recursive: true);

  @override
  Future<void> openFolder(String folder) => launchUrl(Uri.directory(folder));
}
