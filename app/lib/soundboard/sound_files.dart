import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:soundboard/soundboard.dart';

/// A file that the person picked, which can be anything.
typedef PickedSound = ({
  String name,
  int size,
  Future<Uint8List> Function() read,
});

/// Where sounds come from, and where they stay.
abstract interface class SoundFiles {
  /// Null if the person picks none.
  Future<PickedSound?> pick();

  /// Turns the contents of a file into a sound. Throws a [SoundException] if it can't.
  Future<Int16List> decode(Uint8List file);

  Future<void> save(String id, Int16List sound);

  /// Null if it is gone.
  Future<Int16List?> load(String id);
  Future<void> delete(String id);
}

/// Keeps the sounds in a folder of the app's own. It keeps what came out of the files that
/// people pick, so those are read only once.
class SystemSoundFiles implements SoundFiles {
  const SystemSoundFiles([this._folder = getApplicationSupportDirectory]);

  final Future<Directory> Function() _folder;

  static const _types = [
    XTypeGroup(
      label: 'Sounds',
      extensions: ['wav', 'ogg', 'mp3', 'WAV', 'OGG', 'MP3'],
    ),
  ];

  @override
  Future<PickedSound?> pick() async {
    final file = await openFile(acceptedTypeGroups: _types);
    return file == null
        ? null
        : (name: file.name, size: await file.length(), read: file.readAsBytes);
  }

  @override
  Future<Int16List> decode(Uint8List file) => readSound(file);

  Future<File> _file(String id) async =>
      File('${(await _folder()).path}/sounds/$id.pcm');

  @override
  Future<void> save(String id, Int16List sound) async {
    final file = await _file(id);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(
      sound.buffer.asUint8List(sound.offsetInBytes, sound.lengthInBytes),
      flush: true,
    );
  }

  @override
  Future<Int16List?> load(String id) async {
    try {
      final file = await _file(id);
      // Nobody else writes here, but a damaged disk or a curious person can.
      const longest = (longestSound + 1) * soundRate * 2;
      if (await file.length() > longest) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty
          ? null
          : Uint8List.fromList(bytes).buffer.asInt16List(0, bytes.length ~/ 2);
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> delete(String id) async {
    try {
      await (await _file(id)).delete();
    } on FileSystemException {
      // It is gone already.
    }
  }
}
