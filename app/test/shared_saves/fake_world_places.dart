import 'dart:io';

import 'package:null9/shared_saves/folder_rules.dart';
import 'package:null9/shared_saves/world_places.dart';
import 'package:path/path.dart' as p;

/// A home folder that is made for one test.
class FakeWorldPlaces implements WorldPlaces {
  FakeWorldPlaces() {
    home = Directory(
      Directory.systemTemp.createTempSync('worlds').resolveSymbolicLinksSync(),
    );
    state = Directory(p.join(home.path, '.null9'))..createSync();
  }

  late final Directory home;
  late final Directory state;
  int? free;
  String? picked;
  final opened = <String>[];

  void clean() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  }

  /// A folder for a world, which is there.
  String folder(String name) {
    final path = p.normalize(p.join(home.path, 'games', 'saves', name));
    Directory(path).createSync(recursive: true);
    return path;
  }

  @override
  late final Future<FolderRules> rules = Future.value(
    FolderRules.linux(environment: {'HOME': home.path}, own: [state.path]),
  );

  @override
  int? freeSpace(String folder) => free;

  @override
  Future<void> openFolder(String folder) async => opened.add(folder);

  @override
  Future<String?> pickFolder() async => picked;

  @override
  Future<Directory> stateFolder() async => state;
}
