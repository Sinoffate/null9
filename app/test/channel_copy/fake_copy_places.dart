import 'dart:io';

import 'package:null9/channel_copy/copy_places.dart';

/// Uses a folder of its own.
class FakeCopyPlaces implements CopyPlaces {
  FakeCopyPlaces(this.root);

  final Directory root;
  Directory? picked;
  int? free;
  final opened = <String>[];

  /// In place of the usual one. It may not be there.
  Directory? states;

  Directory get documents => Directory('${root.path}/Documents');

  @override
  Future<String?> usualFolder() async => documents.path;
  @override
  Future<String?> pickFolder() async => picked?.path;
  @override
  int? freeSpace(String folder) => free;
  @override
  Future<Directory> stateFolder() async =>
      states ?? await Directory('${root.path}/state').create(recursive: true);
  @override
  Future<void> openFolder(String folder) async => opened.add(folder);
}
