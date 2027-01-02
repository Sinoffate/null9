import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Runs [body] as if the folder [locked] could not be read. Rights don't do that in a test,
/// because whoever runs it may be allowed to read everything.
T withLockedFolder<T>(String locked, T Function() body) =>
    IOOverrides.runWithIOOverrides(body, _Locks(locked));

final class _Locks extends IOOverrides {
  _Locks(this._locked);
  final String _locked;

  @override
  Directory createDirectory(String path) {
    final folder = super.createDirectory(path);
    return path == _locked ? _LockedFolder(folder) : folder;
  }
}

class _LockedFolder extends Fake implements Directory {
  _LockedFolder(this._folder);
  final Directory _folder;

  @override
  bool existsSync() => _folder.existsSync();

  @override
  String resolveSymbolicLinksSync() => _folder.resolveSymbolicLinksSync();

  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => throw FileSystemException('Locked', _folder.path);
}
