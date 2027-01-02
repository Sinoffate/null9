import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../files/outgoing_file.dart';
import 'line_sync.dart';
import 'sealed_files.dart';
import 'synced_direct.dart';

/// Brings the files of private messages to this device, and gives those of this device to
/// the others: straight from one to the other where that works, and through the server
/// otherwise. The server deletes a file once every device has it, so each keeps its own.
class DirectFiles {
  DirectFiles(this._direct, this._files);

  final SyncedDirect _direct;
  final SealedFiles _files;

  /// What comes by itself. Larger ones come when the person asks for them.
  static const largest = 25 * 1000 * 1000;

  static const _keptFor = Duration(days: 30);

  /// A day more than the server keeps files, because clocks differ.
  static const _longest = Duration(days: 31);

  /// How long a file may take to get to the server after its message.
  static var mayBeLate = const Duration(hours: 1);

  /// What is on this device.
  final _here = <String>{};

  /// Until when a file has to be saved. Null if it is here, or still comes by itself. In the
  /// past if the server has it no more.
  DateTime? loadBy(SealedFile file, DateTime sentAt) {
    if (_here.contains(file.id)) return null;
    if (_absent.contains(file.id) &&
        !DateTime.now().isBefore(sentAt.add(mayBeLate))) {
      return sentAt;
    }
    final end = sentAt.add(_keptFor);
    return file.size <= largest && end.isAfter(DateTime.now()) ? null : end;
  }

  /// The conversation of each file, and the device that sent it, if it was not this one.
  final _places = <String, ({String conversation, String? from})>{};

  /// Files of this device that the server hasn't got, also after a restart.
  final _unsent = <String>{};
  static const _unsentNote = 'unsent_files';

  /// What the server has to hear that this device has.
  static const _hadNote = 'had_files';

  /// Files whose message may not be stored yet.
  final _fresh = <String>{};

  /// Files that could not be had, until there is news of them or the app starts again.
  final _absent = <String>{};

  /// Files that the server got since this device asked for them.
  final _arrived = <String>{};

  /// Files that the others may be fetching now.
  final _handing = <String>{};

  final _had = <String>{};
  final _uploads = <String, Future<void>>{};

  Future<Set<String>> _read(String name) async => {
    ...?(await _direct.store.note(name: name))?.split(' '),
  };

  Future<void> _write(String name, Set<String> ids) => _direct.store.setNote(
    name: name,
    text: ids.isEmpty ? null : ids.join(' '),
  );

  Future<void> open() async {
    _here.addAll(await _files.all());
    _unsent.addAll(await _read(_unsentNote));
    _had.addAll(await _read(_hadNote));
  }

  /// Says where a file is from, so that it can be asked for.
  void know(String id, {required String conversation, String? from}) {
    // Someone else could name the same file in another conversation later.
    if (_places[id] case final known? when known.from != null) return;
    _places[id] = (conversation: conversation, from: from?.split(':').last);
  }

  void _checkOpen() {
    // Whoever signs out must not wait for the rest.
    if (_direct.isClosed) throw ApiException.offline;
  }

  // Files of this device.

  /// Seals [file] for a message in [line]. The server gets it only if not everyone can have
  /// it directly.
  Future<SealedFile> add(
    LineSync line,
    OutgoingFile file,
    void Function(double part) onProgress,
  ) async {
    final sealed = await _files.add(line.id, file);
    final id = sealed.id;
    _fresh.add(id);
    _here.add(id);
    _places[id] = (conversation: line.id, from: null);
    if (line.links.isComplete) {
      _unsent.add(id);
      await _write(_unsentNote, _unsent);
      return sealed;
    }
    try {
      await _files.upload(id, onProgress: onProgress);
    } on Object {
      await _files.remove([id]);
      rethrow;
    }
    return sealed;
  }

  /// Makes sure that the server has those of [ids] that are kept here.
  Future<void> upload(Iterable<String> ids) async {
    for (final id in ids) {
      if (_unsent.contains(id)) {
        await (_uploads[id] ??= _upload(id).whenComplete(() {
          _uploads.remove(id)?.ignore();
        }));
      }
    }
  }

  Future<void> _upload(String id) async {
    try {
      await _files.upload(id, onProgress: (_) => _checkOpen());
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
      // The message was deleted, or everyone has it by now.
    } on FileSystemException {
      // It is gone from this device.
    }
    await _wasSent(id);
  }

  Future<void> _wasSent(String id) async {
    if (!_unsent.remove(id)) return;
    _checkOpen();
    await _write(_unsentNote, _unsent);
  }

  /// Whether a message of this device may have files that [handOver] has to know of.
  bool get hasOwn => _fresh.isNotEmpty || _unsent.isNotEmpty;

  /// The others have a message of this device. Waits until they have its files too, or gives
  /// those to the server.
  Future<void> handOver(LineSync line, Iterable<SealedFile> files) async {
    for (final file in files) {
      _fresh.remove(file.id);
      if (!_unsent.contains(file.id)) continue;
      _handing.add(file.id);
      try {
        if (await line.links.isTaken(file.id)) {
          await _wasSent(file.id);
        } else {
          _checkOpen();
          await upload([file.id]);
        }
      } finally {
        _handing.remove(file.id);
      }
    }
  }

  /// The messages with these are deleted.
  Future<void> forget(Iterable<String> ids) async {
    _fresh.removeAll(ids);
    _here.removeAll(ids);
    ids.forEach(_places.remove);
    await _files.remove(ids);
    if (!_unsent.any(ids.contains)) return;
    _unsent.removeAll(ids);
    await _write(_unsentNote, _unsent);
  }

  /// Some of the sealed bytes of a file, for another device in [line].
  Future<Uint8List?> pieceOf(
    LineSync line,
    String id,
    int offset,
    int most,
  ) async => _places[id]?.conversation == line.id
      ? _files.piece(id, offset, most)
      : null;

  // Files of others.

  /// Makes sure that [file] is here. Fails if nobody has it any more.
  Future<void> bring(
    SealedFile file, {
    void Function(int received)? onProgress,
  }) async {
    final id = file.id;
    final place = _places[id];
    final links = _direct.lineOf(place?.conversation)?.links;
    final isNew = await _files.bring(
      file,
      directly: links == null
          ? null
          : (part, size, tell) async {
              final isHere = await links.fetch(
                id,
                part,
                size,
                from: place!.from ?? '',
                onProgress: tell,
              );
              if (!isHere) _checkOpen();
              return isHere;
            },
      onProgress: (received) {
        _checkOpen();
        onProgress?.call(received);
      },
    );
    _here.add(id);
    final wasAbsent = _absent.remove(id);
    if (!isNew) return;
    links?.tellHave(id);
    _checkOpen();
    // It no longer has to say until when it is there.
    if (wasAbsent || file.size > largest) {
      _direct.showAgain(place?.conversation);
    }
    _had.add(id);
    await _write(_hadNote, _had);
    _direct.run(_tell);
  }

  /// Takes [file] from another device of this person, which sent it again as [sentAs].
  Future<void> bringCopied(SealedFile file, String sentAs) async {
    await _files.bring(file, sentAs: sentAs, onProgress: (_) => _checkOpen());
    _here.add(file.id);
    _absent.remove(file.id);
    _direct.showAgain(_places[file.id]?.conversation);
  }

  /// Makes sure that a file is here that the person waits for. If the server has it no more, this looks
  /// for another device that does.
  Future<void> bringNow(
    SealedFile file, {
    void Function(int received)? onProgress,
  }) async {
    try {
      await bring(file, onProgress: onProgress);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.notFound) rethrow;
      await _direct.lineOf(_places[file.id]?.conversation)?.links.settled();
      _checkOpen();
      await bring(file, onProgress: onProgress);
    }
  }

  /// Tells the server what this device has, now or once that works.
  Future<void> _tell() =>
      _telling ??= _tellAll().whenComplete(() => _telling = null);
  Future<void>? _telling;

  Future<void> _tellAll() async {
    for (final id in {..._had}) {
      _checkOpen();
      try {
        await _direct.api.haveFile(id);
      } on ApiException catch (error) {
        if (!isRefusal(error)) rethrow;
        // An older server. It keeps the file.
      }
      _checkOpen();
      _had.remove(id);
      await _write(_hadNote, _had);
    }
  }

  /// The server got a file after its message.
  void arrived(String id) {
    _absent.remove(id);
    _arrived.add(id);
    _direct.run(look);
  }

  /// There is a connection again, so news may have been missed.
  void lookAgain() {
    _absent.clear();
    _direct.run(look);
  }

  Future<void>? _looking;
  bool _looksAgain = false;

  /// Brings what is missing, and deletes what no message has any more.
  Future<void> look() async {
    if (_looking != null) {
      _looksAgain = true;
      return;
    }
    final looking = _looking = _look();
    try {
      await looking;
    } finally {
      _looking = null;
    }
    if (_looksAgain) {
      _looksAgain = false;
      _direct.run(look);
    }
  }

  Future<void> _look() async {
    await _tell();
    // Before the messages are read, because more can come with new ones meanwhile.
    final present = await _files.present();
    final unsent = {..._unsent}..removeAll(_fresh);
    final all = await _direct.store.files();
    for (final one in all) {
      know(one.file.id, conversation: one.conversationId, from: one.from);
    }
    final known = {for (final one in all) one.file.id};
    final gone = unsent..removeAll(known);
    if (gone.isNotEmpty) {
      _unsent.removeAll(gone);
      await _write(_unsentNote, _unsent);
    }
    await _files.removeOthers(present, known);
    final since = DateTime.now().subtract(_longest).millisecondsSinceEpoch;
    for (final one in all) {
      final file = one.file;
      if (_direct.isClosed || _looksAgain) return;
      if (one.from == _direct.ownIdentity) {
        // A crash may have come before the others had it.
        if (!_handing.contains(file.id)) await upload([file.id]);
        continue;
      }
      if (one.from == null ||
          one.sentAt < since ||
          file.size > largest ||
          _absent.contains(file.id) ||
          !_direct.takesFilesFrom(one.conversationId, one.from!)) {
        continue;
      }
      _arrived.remove(file.id);
      try {
        await bring(file);
      } on ApiException catch (error) {
        if (!isRefusal(error)) rethrow;
        if (_arrived.contains(file.id)) {
          _looksAgain = true;
        } else {
          _absent.add(file.id);
          _direct.showAgain(one.conversationId);
        }
      } on FileSystemException {
        // The disk may be full. The server keeps it for now.
        return;
      }
    }
  }
}
