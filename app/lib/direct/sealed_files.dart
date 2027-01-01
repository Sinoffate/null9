import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../files/outgoing_file.dart';

const _damaged = ApiException(
  ApiProblem.refused,
  'This file is damaged, or someone changed it, so it was not opened.',
);

/// Files of private messages, which are sealed on this device before the server gets them.
class SealedFiles {
  const SealedFiles(this._api, {this._temporary = getTemporaryDirectory});

  final Null9Api _api;
  final Future<Directory> Function() _temporary;

  /// Seals [file] and hands the sealed form to the server. Answers what the message needs to
  /// say about it.
  ///
  /// It is sealed as a whole first. Reading it a second time could seal something else under
  /// the same key.
  Future<SealedFile> upload(
    String conversationId,
    OutgoingFile file, {
    void Function(double part)? onProgress,
  }) => withFolder((folder) async {
    final sealer = FileSealer();
    final key = sealer.key();
    final sealed = File(path.join(folder.path, 'sealed'));
    final out = await sealed.open(mode: FileMode.write);
    var size = 0;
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
    return SealedFile(
      id: await _send(conversationId, sealed, onProgress),
      name: file.name,
      size: size,
      mediaType: 'application/octet-stream',
      key: key,
    );
  });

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
    final sealedSize = await sealed.length();
    final id = await _api.direct.announceFile(conversationId, sealedSize);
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
    return id;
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

  /// The content of a sealed file, all in memory.
  Future<Uint8List> read(SealedFile file, {required int limit}) async {
    final sealed = await _api.readFile(
      file.id,
      limit: sealedFileSize(size: limit),
    );
    return _open(file, (opener) async {
      final bytes = BytesBuilder(copy: false)
        ..add(await opener.push(bytes: sealed))
        ..add(await opener.finish());
      return bytes.takeBytes();
    });
  }

  /// Writes a sealed file to [target], readable. Nothing is left there if any of it is wrong.
  Future<void> download(
    SealedFile file,
    File target, {
    void Function(int received)? onProgress,
  }) => withFolder((folder) async {
    final sealed = File(path.join(folder.path, 'sealed'));
    await _api.downloadFile(
      file.id,
      sealed,
      size: sealedFileSize(size: file.size),
      onProgress: onProgress,
    );
    try {
      await _open(file, (opener) async {
        final out = await target.open(mode: FileMode.write);
        try {
          await for (final part in sealed.openRead()) {
            await out.writeFrom(await opener.push(bytes: part));
          }
          await out.writeFrom(await opener.finish());
        } finally {
          await out.close();
        }
      });
    } on ApiException {
      if (target.existsSync()) await target.delete();
      rethrow;
    }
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

  /// Runs [work] with a folder of its own, which is gone afterwards.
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
