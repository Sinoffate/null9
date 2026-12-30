import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';

import 'tone_choice.dart';
import 'tones.dart';
import 'wav_reader.dart';

/// Keeps the sound files that the person picked. They stay on this device, and nothing here
/// goes near a call.
///
/// Only the bare sound is kept, under a name made from it, and not the file itself.
class OwnSounds {
  const OwnSounds([this._appFolder = getApplicationSupportDirectory]);

  static const maxBytes = 2 * 1000 * 1000;
  static const _maxKept = maxSoundSeconds * toneRate * 2;

  final Future<Directory> Function() _appFolder;

  Future<Directory> _folder() async =>
      Directory('${(await _appFolder()).path}/sounds');

  Future<File> _file(String id) async => File('${(await _folder()).path}/$id');

  /// Copies [file]. Throws a [SoundProblem] if it can't be used.
  Future<OwnSound> add(XFile file) async {
    try {
      final read = BytesBuilder(copy: false);
      // Counts what arrives, because a size can be wrong or change.
      await for (final part in file.openRead(0, maxBytes + 1)) {
        read.add(part);
      }
      if (read.length > maxBytes) {
        throw const SoundProblem(
          'This file is larger than 2 MB. Choose a smaller one.',
        );
      }
      final bytes = read.takeBytes();
      // On Windows, this can begin with a part of the folder.
      final name = file.name.split(RegExp(r'[/\\]')).last;
      return await keep(await _decode(bytes), name);
    } on SoundProblem {
      rethrow;
    } on Object {
      throw const SoundProblem('Null9 could not read this file.');
    }
  }

  /// Keeps [samples] themselves, for which people see [name].
  Future<OwnSound> keep(Int16List samples, String name) async {
    final kept = _bytes(samples);
    final id = _idOf(kept);
    final folder = await _folder();
    await folder.create(recursive: true);
    final half = File('${folder.path}/$id.part');
    await half.writeAsBytes(kept, flush: true);
    await half.rename('${folder.path}/$id');
    return OwnSound(id: id, name: name);
  }

  /// What [samples] are kept under. Equal sounds have the same one.
  static String idOf(Int16List samples) => _idOf(_bytes(samples));

  static String _idOf(Uint8List bytes) => '${sha256.convert(bytes)}';

  static Future<Int16List> _decode(Uint8List bytes) =>
      Isolate.run(() => readWav(bytes));

  static Uint8List _bytes(Int16List samples) {
    final bytes = ByteData(samples.lengthInBytes);
    for (var i = 0; i < samples.length; i++) {
      bytes.setInt16(i * 2, samples[i], Endian.little);
    }
    return bytes.buffer.asUint8List();
  }

  /// Null if the copy is gone or damaged.
  Future<Int16List?> read(OwnSound sound) async {
    try {
      final file = await _file(sound.id);
      if (await file.length() > _maxKept) return null;
      final bytes = await file.readAsBytes();
      if ('${sha256.convert(bytes)}' != sound.id) return null;
      final data = ByteData.sublistView(bytes);
      return Int16List.fromList([
        for (var at = 0; at < bytes.length; at += 2)
          data.getInt16(at, Endian.little),
      ]);
    } on Object {
      return null;
    }
  }

  /// Deletes the copies that are not among [used].
  Future<void> keepOnly(Iterable<OwnSound> used) async {
    final ids = {for (final sound in used) sound.id};
    try {
      final folder = await _folder();
      if (!await folder.exists()) return;
      await for (final entry in folder.list(followLinks: false)) {
        if (entry is File && !ids.contains(entry.uri.pathSegments.last)) {
          await entry.delete();
        }
      }
    } on FileSystemException {
      // The next start tries again.
    }
  }
}
