import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../channel_copy/copy_places.dart';
import 'folder_rules.dart';

/// Where shared worlds are on this device.
abstract interface class WorldPlaces {
  /// Null where no game keeps a world in a folder that someone could pick.
  static WorldPlaces? forThisSystem() => switch (defaultTargetPlatform) {
    TargetPlatform.windows || TargetPlatform.linux => SystemWorldPlaces(),
    _ => null,
  };

  /// Which folders a world may be in.
  Future<FolderRules> get rules;

  /// Null if the person picks none.
  Future<String?> pickFolder();

  /// The bytes that are free there, or null if nobody knows.
  int? freeSpace(String folder);

  /// Where the app keeps which folder is whose, and a save on its way.
  Future<Directory> stateFolder();

  /// Shows a folder in the window that the system has for them.
  Future<void> openFolder(String folder);
}

class SystemWorldPlaces implements WorldPlaces {
  static const _system = SystemCopyPlaces();

  @override
  late final Future<FolderRules> rules = () async {
    return FolderRules.ofThisComputer(
      own: [
        (await getApplicationSupportDirectory()).path,
        (await getApplicationCacheDirectory()).path,
      ],
    );
  }();

  @override
  Future<String?> pickFolder() => _system.pickFolder();

  @override
  int? freeSpace(String folder) => _system.freeSpace(folder);

  @override
  Future<Directory> stateFolder() async => Directory(
    p.join((await getApplicationSupportDirectory()).path, 'shared-worlds'),
  ).create(recursive: true);

  @override
  Future<void> openFolder(String folder) => _system.openFolder(folder);
}
