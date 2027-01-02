import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../files/outgoing_file.dart';
import '../random_id.dart';

const _damaged = ApiException(
  ApiProblem.refused,
  'This file is damaged, or someone changed it, so it was not opened.',
);

/// Gets the sealed bytes of a file straight from another device, and adds them to [part],
/// which may have the first ones already. Answers whether all came.
typedef FetchDirectly = Future<bool> Function(
  File part,
  int size,
  void Function(int received) onProgress,
);

/// Files of private messages. They are sealed on this device before anyone else gets them,
/// and what is kept here stays sealed.
class SealedFiles {
  SealedFiles(
    this._api, {
    required this._folder,
    this._temporary = getTemporaryDirectory,
  });

  final Null9Api _api;

  /// Where the files of this account stay.
  final Future<Directory> Function() _folder;
  final Future<Directory> Function() _temporary;

  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  /// The server makes the ids, so one could name any file on this device.
  Future<File> _place(String id) async {
    if (!_id.hasMatch(id)) throw ApiException.notNull9;
    return File(path.join((await _folder()).path, id));
  }

  /// The ids of all files that are here.
  Future<Set<String>> all() async => {
    await for (final one in (await _folder()).list())
      if (_id.hasMatch(path.basename(one.path))) path.basename(one.path),
  };

  static File _partOf(File file) => File('${file.path}.part');

  Future<bool> has(String id) async => (await _place(id)).exists();

  /// Seals [file], keeps it here and tells the server about it, but doesn't send it yet.
  /// Answers what the message needs to say about it.
  ///
  /// It is sealed as a whole first. Reading it a second time could seal something else under
  /// the same key.
  Future<SealedFile> add(String conversationId, OutgoingFile file) async {
    final sealer = FileSealer();
    final key = sealer.key();
    final name = randomId();
    _added.add(name);
    final sealed = _partOf(await _place(name));
    var size = 0;
    try {
      final out = await sealed.open(mode: FileMode.write);
      try {
        await for (final part in file.open()) {
          size += part.length;
          await out.writeFrom(await sealer.push(bytes: part));
        }
        await out.writeFrom(await sealer.finish());
      } finally {
        await out.close();
        sealer.dispose();
      }
      final id = await _api.direct.announceFile(
        conversationId,
        await sealed.length(),
      );
      _added.add(id);
      await sealed.rename((await _place(id)).path);
      return SealedFile(
        id: id,
        name: file.name,
        size: size,
        mediaType: 'application/octet-stream',
        key: key,
      );
    } on Object {
      await _delete(sealed);
      rethrow;
    }
  }

  /// Hands a file that is kept here to the server.
  Future<void> upload(
    String id, {
    void Function(double part)? onProgress,
  }) async => _upload(id, await _place(id), onProgress);

  /// How large a file that is kept here is, sealed. Null if it is not here.
  Future<int?> sizeOf(String id) async {
    try {
      return await (await _place(id)).length();
    } on FileSystemException {
      return null;
    }
  }

  /// Hands a file that is kept here to the server once more, as it is, for
  /// [conversationId]. Answers its id there.
  Future<String> sendAgain(
    String conversationId,
    String id, {
    void Function(double part)? onProgress,
  }) async => _send(conversationId, await _place(id), onProgress);

  /// Waits until a file is not on its way here any more, whether it came or not.
  Future<void> _settled(String id) async {
    while (_bringing.containsKey(id)) {
      try {
        await _bringing[id]!.done;
      } on Exception {
        // Whoever asked for it hears of that.
      }
    }
  }

  /// Deletes files from this device, if they are here.
  Future<void> remove(Iterable<String> ids) async {
    for (final id in ids) {
      final file = await _place(id);
      await _delete(file);
      await _delete(_partOf(file));
    }
  }

  /// What was sealed since the app started. Its message may not be stored yet.
  final _added = <String>{};

  /// Everything in the folder now, also what a crash left.
  Future<List<File>> present() async => [
    await for (final one in (await _folder()).list())
      if (one is File) one,
  ];

  /// Deletes those of [files] that don't belong to one of [ids].
  Future<void> removeOthers(List<File> files, Set<String> ids) async {
    for (final file in files) {
      final id = path.basename(file.path).split('.').first;
      if (ids.contains(id)) continue;
      if (_added.contains(id) || _bringing.containsKey(id)) continue;
      await _delete(file);
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } on FileSystemException {
      // It is sealed, and goes the next time.
    }
  }

  /// Some of the sealed bytes of a file, for another device. Null if there are none.
  Future<Uint8List?> piece(String id, int offset, int most) async {
    try {
      final file = await (await _place(id)).open();
      try {
        if (offset < 0 || offset >= await file.length()) return null;
        await file.setPosition(offset);
        return await file.read(most);
      } finally {
        await file.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  final _bringing = <String, _Bringing>{};

  /// Makes sure that a file is on this device, whole. It comes [directly] if possible, and
  /// otherwise from the server, which may have it under another id, [sentAs]. Answers false
  /// if it was here already.
  Future<bool> bring(
    SealedFile file, {
    FetchDirectly? directly,
    String? sentAs,
    void Function(int received)? onProgress,
  }) async {
    if (await has(file.id)) return false;
    // Someone may be looking for it where it was at first, and not find it.
    while (sentAs != null && _bringing.containsKey(file.id)) {
      await _settled(file.id);
      if (await has(file.id)) return false;
    }
    // Whoever asks while it is on its way gets the same one.
    final running = _bringing[file.id] ??= _Bringing((tell) async {
      try {
        await _bring(file, directly, sentAs ?? file.id, tell);
      } finally {
        _bringing.remove(file.id);
      }
    });
    if (onProgress != null) running.listeners.add(onProgress);
    await running.done;
    return true;
  }

  Future<void> _bring(
    SealedFile file,
    FetchDirectly? directly,
    String idThere,
    void Function(int received) onProgress,
  ) async {
    final kept = await _place(file.id);
    final part = _partOf(kept);
    final size = sealedFileSize(size: file.size);
    if (directly != null && await directly(part, size, onProgress)) {
      if (await _isWhole(file, part)) {
        await part.rename(kept.path);
        return;
      }
      await _delete(part);
    }
    await _api.downloadFile(idThere, part, size: size, onProgress: onProgress);
    if (!await _isWhole(file, part)) {
      await _delete(part);
      throw _damaged;
    }
    await part.rename(kept.path);
  }

  /// Whether all of it can be opened. The server deletes a file once every device said that
  /// it has it, so this comes before that.
  static Future<bool> _isWhole(SealedFile file, File sealed) async {
    try {
      await _open(file, (opener) => _openAll(opener, sealed, (_) async {}));
      return true;
    } on ApiException {
      return false;
    }
  }

  static Future<void> _openAll(
    FileOpener opener,
    File sealed,
    Future<void> Function(Uint8List bytes) take,
  ) async {
    await for (final part in sealed.openRead()) {
      await take(await opener.push(bytes: part));
    }
    await take(await opener.finish());
  }

  /// The content of a file that is here, all in memory.
  Future<Uint8List> read(SealedFile file, {required int limit}) async {
    final sealed = await _place(file.id);
    if (await sealed.length() > sealedFileSize(size: limit)) {
      throw const ApiException(
        ApiProblem.refused,
        'That file is too large to show.',
      );
    }
    return _open(file, (opener) async {
      final bytes = BytesBuilder(copy: false);
      await _openAll(opener, sealed, (part) async => bytes.add(part));
      return bytes.takeBytes();
    });
  }

  /// Writes a file that is here to [target], readable. Nothing is left there if any of it is
  /// wrong.
  Future<void> save(SealedFile file, File target) async {
    final sealed = await _place(file.id);
    try {
      await _open(file, (opener) async {
        final out = await target.open(mode: FileMode.write);
        try {
          await _openAll(opener, sealed, out.writeFrom);
        } finally {
          await out.close();
        }
      });
    } on ApiException {
      if (target.existsSync()) await target.delete();
      rethrow;
    }
  }

  /// The same for a copy of the history. [pack] writes it to a path, sealed already.
  Future<SealedFile> uploadSealed(
    String conversationId,
    Future<PackedHistory> Function(String path) pack, {
    void Function(double part)? onProgress,
  }) => withFolder((folder) async {
    final sealed = File(path.join(folder.path, 'sealed'));
    final packed = await pack(sealed.path);
    return SealedFile(
      id: await _send(conversationId, sealed, onProgress),
      name: 'history',
      size: packed.size,
      mediaType: 'application/octet-stream',
      key: packed.key,
    );
  });

  Future<String> _send(
    String conversationId,
    File sealed,
    void Function(double part)? onProgress,
  ) async {
    final id = await _api.direct.announceFile(
      conversationId,
      await sealed.length(),
    );
    await _upload(id, sealed, onProgress);
    return id;
  }

  Future<void> _upload(
    String id,
    File sealed,
    void Function(double part)? onProgress,
  ) async {
    final sealedSize = await sealed.length();
    var sent = 0;
    try {
      await _api.uploadFile(
        id,
        sealedSize,
        sealed.openRead().map((part) {
          sent += part.length;
          onProgress?.call(sent / sealedSize);
          return part;
        }),
      );
    } on ApiException {
      try {
        await _api.cancelFile(id);
      } on ApiException {
        // The server removes it by itself after a while.
      }
      rethrow;
    }
  }

  /// Loads a sealed file and runs [work] with its path. It stays sealed, and is gone after.
  Future<T> withSealed<T>(
    SealedFile file,
    Future<T> Function(String path) work, {
    void Function(double part)? onProgress,
  }) => withFolder((folder) async {
    final sealed = File(path.join(folder.path, 'sealed'));
    final size = sealedFileSize(size: file.size);
    await _api.downloadFile(
      file.id,
      sealed,
      size: size,
      onProgress: (received) => onProgress?.call(received / size),
    );
    return work(sealed.path);
  });

  static Future<T> _open<T>(
    SealedFile file,
    Future<T> Function(FileOpener opener) work,
  ) async {
    final FileOpener opener;
    try {
      opener = FileOpener(key: file.key);
    } on MessageError {
      throw _damaged;
    }
    try {
      return await work(opener);
    } on MessageError {
      throw _damaged;
    } finally {
      opener.dispose();
    }
  }

  /// Runs [work] with an empty folder for sealed files, which is gone after.
  Future<T> withFolder<T>(Future<T> Function(Directory folder) work) async {
    final folder = await (await _temporary()).createTemp('sealed');
    try {
      return await work(folder);
    } finally {
      try {
        await folder.delete(recursive: true);
      } on FileSystemException {
        // It holds only sealed bytes, and the system clears that folder by itself.
      }
    }
  }
}

/// A file on its way here, with everyone who wants to know how far it is.
class _Bringing {
  _Bringing(Future<void> Function(void Function(int received) tell) work) {
    done = work((received) {
      for (final listener in listeners) {
        listener(received);
      }
    });
  }

  final listeners = <void Function(int received)>[];
  late final Future<void> done;
}
