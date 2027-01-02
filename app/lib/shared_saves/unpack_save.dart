import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../files/file_saver.dart' show markAsFromElsewhere;
import 'folder_rules.dart';
import 'save_archive.dart';
import 'save_exception.dart';

/// Makes [folder] hold exactly what is in [save], a zip file that someone else made. What was
/// in it before goes into the folder "Put aside by Null9" next to it, which keeps the last 3.
///
/// All of [save] is unpacked and checked in a new folder first, so whatever goes wrong,
/// [folder] stays as it was. Null9 only writes the files. It never opens or starts one.
///
/// Throws a [SaveRefused], a [SaveFolderException], or a [FileSystemException] when the drive
/// is full, or a game still has a file open. Runs away from the thread that draws the screen.
Future<void> unpackSave(
  File save,
  String folder, {
  required FolderRules rules,
  SaveLimits limits = const SaveLimits(),
  DateTime? now,
}) {
  final time = now ?? DateTime.now();
  return Isolate.run(() => _unpack(save, folder, rules, limits, time));
}

const _keptAside = 3;
const _unpacking = 'Unpacking ';

Future<void> _unpack(
  File save,
  String picked,
  FolderRules rules,
  SaveLimits limits,
  DateTime now,
) async {
  final world = realWorldFolder(picked, rules);
  final file = save.openSync();
  try {
    final archive = SaveArchive.read(file, limits);
    final aside = _asideFor(world);
    try {
      _removeLeftovers(aside, now);
      final fresh = _newFolder(aside);
      try {
        await writeSave(archive, fresh);
        _putInPlace(fresh, world, aside, now);
      } finally {
        if (fresh.existsSync()) _tryToDelete(fresh);
      }
    } finally {
      // Only works if there is nothing in it.
      _tryToDelete(aside, recursive: false);
    }
  } finally {
    file.closeSync();
  }
}

/// Where the folder really is, once the links are followed. Only its last part may be
/// missing.
Directory realWorldFolder(String picked, FolderRules rules) {
  if (!rules.allows(picked)) throw const SaveFolderException();
  final path = p.normalize(picked);
  final String real;
  try {
    real = switch (FileSystemEntity.typeSync(path)) {
      FileSystemEntityType.directory => Directory(
        path,
      ).resolveSymbolicLinksSync(),
      // Not a link that leads nowhere either.
      FileSystemEntityType.notFound
          when FileSystemEntity.typeSync(path, followLinks: false) ==
              FileSystemEntityType.notFound =>
        p.join(
          Directory(p.dirname(path)).resolveSymbolicLinksSync(),
          p.basename(path),
        ),
      _ => throw const SaveFolderException(),
    };
  } on FileSystemException {
    throw const SaveFolderException();
  }
  if (!rules.allows(real)) throw const SaveFolderException();
  return Directory(real);
}

/// Next to the world, so that it is on the same drive and moving takes no time.
Directory _asideFor(Directory world) {
  final aside = Directory(p.join(world.parent.path, asideName));
  aside.createSync();
  if (FileSystemEntity.typeSync(aside.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const SaveFolderException();
  }
  return aside;
}

/// Not the system's way to make one for a moment, which only this person can read. A game server
/// may run as someone else.
Directory _newFolder(Directory aside) {
  final random = Random.secure();
  while (true) {
    final number = [for (var i = 0; i < 4; i++) random.nextInt(1 << 32)];
    final folder = Directory(p.join(aside.path, '$_unpacking${number.join()}'));
    if (FileSystemEntity.typeSync(folder.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return folder..createSync();
    }
  }
}

/// Writes all of [archive] into [folder], which should be new and empty. Never writes over
/// anything, and looks before each file whether its folder is still where it should be.
Future<void> writeSave(SaveArchive archive, Directory folder) async {
  final root = folder.resolveSymbolicLinksSync();
  final made = <String>{};

  void check(String path, List<String> parts) {
    if (!p.equals(Directory(path).resolveSymbolicLinksSync(), path)) {
      throw SaveRefused(SaveProblem.leadsElsewhere, parts.join('/'));
    }
  }

  for (final entry in archive.entries) {
    final parts = entry.parts;
    var path = root;
    final folders = entry.isFolder ? parts : parts.take(parts.length - 1);
    for (final part in folders) {
      path = p.join(path, part);
      if (!made.add(path)) continue;
      Directory(path).createSync();
      check(path, parts);
    }
    if (entry.isFolder) continue;
    check(path, parts);
    final file = File(p.join(path, parts.last));
    file.createSync(exclusive: true);
    final out = file.openSync(mode: FileMode.writeOnly);
    try {
      for (final piece in archive.contentOf(entry)) {
        out.writeFromSync(piece);
      }
    } finally {
      out.closeSync();
    }
    // Windows then asks before it runs a program from the save.
    if (Platform.isWindows) await markAsFromElsewhere(file.path);
  }
}

void _putInPlace(
  Directory fresh,
  Directory world,
  Directory aside,
  DateTime now,
) {
  final isThere = world.existsSync();
  if (!isThere || world.listSync(followLinks: false).isEmpty) {
    // An empty folder is not worth keeping.
    if (isThere) world.deleteSync();
    try {
      fresh.renameSync(world.path);
    } on FileSystemException {
      if (isThere) world.createSync();
      rethrow;
    }
    return;
  }
  final name = p.basename(world.path);
  var time = now;
  Directory old() => Directory(p.join(aside.path, '$name ${_written(time)}'));
  while (FileSystemEntity.typeSync(old().path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    time = time.add(const Duration(seconds: 1));
  }
  final kept = old();
  swapFolders(fresh, world, kept);
  _removeOldest(aside, name, kept);
}

/// Moves [world] to [old], and [fresh] to where it was. If that fails, [world] is back where
/// it was.
void swapFolders(Directory fresh, Directory world, Directory old) {
  world.renameSync(old.path);
  try {
    fresh.renameSync(world.path);
  } on FileSystemException {
    old.renameSync(world.path);
    rethrow;
  }
}

/// The folder with what was put aside last for the world in [folder], or null. If a computer
/// loses its power while a save takes its place, [folder] is gone and this is where it went.
String? lastPutAside(String folder) {
  final path = p.normalize(folder);
  final aside = Directory(p.join(p.dirname(path), asideName));
  return _putAside(aside, p.basename(path)).firstOrNull?.path;
}

/// Only folders with exactly the names that Null9 gives them for this world, the newest
/// first. None if the folder can't be read.
List<Directory> _putAside(Directory aside, String name) {
  final ours = RegExp(
    '^${RegExp.escape(name)} '
    r'\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d$',
  );
  return [
    for (final found in _foldersIn(aside))
      if (ours.hasMatch(p.basename(found.path))) found,
  ]..sort((one, other) => other.path.compareTo(one.path));
}

/// Tidying up must never look as if unpacking failed.
List<Directory> _foldersIn(Directory folder) {
  try {
    return [...folder.listSync(followLinks: false).whereType<Directory>()];
  } on FileSystemException {
    return const [];
  }
}

void _removeOldest(Directory aside, String name, Directory newest) =>
    _putAside(aside, name)
        .where((found) => !p.equals(found.path, newest.path))
        .skip(_keptAside - 1)
        .forEach(_tryToDelete);

/// A computer that lost its power leaves the new folder behind.
void _removeLeftovers(Directory aside, DateTime now) {
  for (final found in _foldersIn(aside)) {
    if (p.basename(found.path).startsWith(_unpacking) &&
        now.difference(found.statSync().modified) > const Duration(days: 1)) {
      _tryToDelete(found);
    }
  }
}

/// What stays behind does no harm, and the next time tries again.
void _tryToDelete(Directory folder, {bool recursive = true}) {
  try {
    folder.deleteSync(recursive: recursive);
  } on FileSystemException {
    // Another program has a file in it open, or it is not empty.
  }
}

String _written(DateTime time) {
  String two(int number) => '$number'.padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}.${two(time.minute)}.${two(time.second)}';
}
