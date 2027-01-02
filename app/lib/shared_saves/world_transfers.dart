import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../api/models.dart';
import '../api/null9_api.dart';
import 'pack_save.dart';
import 'save_exception.dart';
import 'unpack_save.dart';
import 'world.dart';
import 'world_places.dart';

/// What is under way with a world.
enum WorldStep {
  /// The save comes to this computer.
  getting,

  /// The folder goes to the server as the newest save, or as a copy.
  giving,
  copying,

  /// The world is given back without a new save.
  leaving,
}

enum WorldTrouble {
  /// Someone else took it a moment before.
  faster,

  /// There is a newer save, from someone whose saves this person has not taken here.
  newerSave,

  /// Nobody can unpack this save, for a [SaveProblem]. The world is free again.
  saveRefused,

  /// It isn't the file that the other person sent.
  damaged,
  noSpace,

  /// The folder could not be written, maybe because the game has a file in it open.
  notWritten,

  /// The folder isn't there, or can't be used for a world.
  folderGone,
  emptyFolder,

  /// The game still writes into the folder.
  busy,

  /// Something in the folder can't go to the server, for a [SaveProblem].
  cantSend,
  tooLargeForServer,

  /// It is no longer this person's world.
  released,

  /// Anything else, in the words of the server.
  other,
}

/// Why something with a world did not work out. It stays until the person goes on.
@immutable
class WorldProblem {
  const WorldProblem(
    this.trouble, {
    this.reason,
    this.name,
    this.save,
    this.size,
    this.free,
    this.message,
  });

  final WorldTrouble trouble;
  final SaveProblem? reason;

  /// The file that it is about. Show it only with `shownSaveName`.
  final String? name;

  /// The save that was refused.
  final Save? save;

  /// How much it takes, in bytes.
  final int? size;

  /// How much there is.
  final int? free;
  final String? message;
}

/// What goes on with a world now.
class WorldWork {
  WorldWork._(this.step);

  final WorldStep step;

  /// In bytes. Both are 0 until something moves.
  int get done => _done;
  int _done = 0;
  int get size => _size;
  int _size = 0;

  /// There is no connection. It goes on by itself.
  bool get isWaiting => _isWaiting;
  bool _isWaiting = false;

  final _stopped = Completer<void>();
  bool get isStopping => _stopped.isCompleted;
}

/// What this computer knows about a world. It names nobody, apart from the folder.
class _Note {
  _Note();

  _Note.fromJson(Json json)
    : folder = json['folder'] as String?,
      take = json['take'] as String?,
      base = json['base'] as String?,
      print = json['print'] as String?,
      trusted = {...(json['trusted'] as List).cast<String>()},
      step = switch (json['step']) {
        final String name => WorldStep.values.asNameMap()[name],
        _ => null,
      },
      words = json['words'] as String? ?? '',
      sum = json['sum'] as String?,
      size = json['size'] as int?;

  String? folder;

  /// Which time it was taken on this computer, and the save that came then.
  String? take;
  String? base;

  /// Of the folder after that, as in [FolderLook.print].
  String? print;

  /// The ids of people whose saves the person took here before.
  Set<String> trusted = {};

  /// What was under way when the app closed.
  WorldStep? step;
  String words = '';

  /// Of a packed save that waits to be sent.
  String? sum;
  int? size;

  Json toJson() => {
    'folder': folder,
    'take': take,
    'base': base,
    'print': print,
    'trusted': [...trusted],
    'step': step?.name,
    'words': words,
    'sum': sum,
    'size': size,
  };
}

/// The person doesn't want it any more, or the app closes.
class _Stopped implements Exception {
  const _Stopped();
}

class _Trouble implements Exception {
  const _Trouble(this.problem);

  final WorldProblem problem;
}

/// The shared worlds on this computer: the folder of each, and the saves that come and go. What
/// is under way goes on when the app starts again.
class WorldTransfers extends ChangeNotifier {
  WorldTransfers({
    required this._api,
    required this._owner,
    required this._me,
    required this.places,
    required this._changed,
    this._pause,
  });

  final Null9Api _api;

  /// Which account on which server, because others can use this computer too.
  final String _owner;
  final String _me;
  final WorldPlaces places;

  /// Hears which world is no longer as it was on the server.
  final void Function(WorldPage page) _changed;

  /// Waits in place of a clock, in tests.
  final Future<void> Function(Duration time)? _pause;

  final _notes = <String, _Note>{};
  final _work = <String, WorldWork>{};
  final _problems = <String, WorldProblem>{};
  bool _isDisposed = false;

  /// What is under way with a world, or null.
  WorldWork? workOn(String worldId) => _work[worldId];
  WorldProblem? problemOf(String worldId) => _problems[worldId];

  void dismiss(String worldId) {
    if (_problems.remove(worldId) != null) notifyListeners();
  }

  /// The folder that the person picked for a world here.
  String? folderOf(String worldId) => _notes[worldId]?.folder;

  /// Whether this person has [world], and has it on this computer.
  bool isHere(World world) {
    final take = _notes[world.id]?.take;
    return take != null && world.taken?.id == take;
  }

  /// Whether this computer took a world and did not give it back, as far as it knows.
  bool has(String worldId) =>
      _notes[worldId]?.take != null && !_work.containsKey(worldId);

  /// Whether the newest save is from the person, or from someone whose saves they took here
  /// before. Also if there is none.
  bool trusts(World world) {
    final by = world.newest?.madeBy;
    return by == null ||
        by == _me ||
        (_notes[world.id]?.trusted.contains(by) ?? false);
  }

  /// Whether the world counts as taken here, but its save did not arrive.
  bool isMissing(String worldId) =>
      _notes[worldId]?.step == WorldStep.getting && !_work.containsKey(worldId);

  bool isFolderGone(String worldId) => switch (folderOf(worldId)) {
    final folder? => !Directory(folder).existsSync(),
    null => false,
  };

  /// What is in the folder of a world. Throws the same as [lookAtFolder].
  Future<FolderLook> look(String worldId) async => lookAtFolder(
    folderOf(worldId) ?? (throw const SaveFolderException()),
    rules: await places.rules,
  );

  /// Whether something was written since the world came. Throws the same as [lookAtFolder].
  Future<bool> hasChanged(String worldId) async =>
      isChanged(worldId, await look(worldId));

  bool isChanged(String worldId, FolderLook look) =>
      look.print != _notes[worldId]?.print;

  // What the person can do.

  Future<void> useFolder(String worldId, String folder) async {
    await _load();
    _noteOf(worldId).folder = folder;
    _problems.remove(worldId);
    await _save();
    notifyListeners();
  }

  /// Gives the world to this person, and puts its newest save into [folder].
  Future<void> take(World world, String folder) =>
      _run(world.id, WorldStep.getting, (work) async {
        if (world.newest case final save?) _requireSpace(save, folder);
        final WorldPage page;
        try {
          page = await _api.worlds.take(world.id);
        } on ApiException catch (error) {
          if (error.problem != ApiProblem.worldTaken) rethrow;
          _changed(await _api.worlds.world(world.id));
          throw const _Trouble(WorldProblem(WorldTrouble.faster));
        }
        final note = _noteOf(world.id)
          ..folder = folder
          ..take = page.taken!.id
          ..base = page.newest?.id
          ..print = null
          ..step = page.newest == null ? null : WorldStep.getting;
        await _save();
        _changed(page);
        final save = page.newest;
        if (save == null) return;
        if (!trusts(page) && save.madeBy != world.newest?.madeBy) {
          await _leave(world.id, WorldWork._(WorldStep.leaving));
          throw const _Trouble(WorldProblem(WorldTrouble.newerSave));
        }
        await _get(world.id, note, save, work);
      });

  /// Sends what is in the folder as the newest save, with [words] on what happened.
  Future<void> giveBack(String worldId, {required String words}) =>
      _send(worldId, WorldStep.giving, words);

  /// Sends it to stand beside the others, for a world that someone took away.
  Future<void> keepCopy(String worldId, {required String words}) =>
      _send(worldId, WorldStep.copying, words);

  /// Gives the world back with the save that it had.
  Future<void> giveBackAsItWas(String worldId) =>
      _run(worldId, WorldStep.leaving, (work) => _leave(worldId, work));

  /// Stops what is under way. A world that was coming is free again then, and one that was on
  /// its way back stays here.
  Future<void> cancel(String worldId) async {
    final work = _work[worldId];
    if (work == null || work.isStopping) return;
    work._stopped.complete();
    notifyListeners();
  }

  /// Gets the save again after a problem with it.
  Future<void> tryAgain(String worldId) =>
      _run(worldId, WorldStep.getting, (work) => _getAgain(worldId, work));

  /// Goes on with what was under way when the app closed. Only the first call counts.
  Future<void> goOn() => _goesOn ??= _goOn();
  Future<void>? _goesOn;

  Future<void> _goOn() async {
    await _load();
    if (_isDisposed) return;
    notifyListeners();
    await Future.wait([
      for (final MapEntry(:key, :value) in [..._notes.entries])
        switch (value.step) {
          null => Future<void>.value(),
          WorldStep.getting => tryAgain(key),
          WorldStep.leaving => giveBackAsItWas(key),
          final step => _run(
            key,
            step,
            (work) => _sendPacked(key, value, step, work),
          ),
        },
    ]);
  }

  /// The files in a save, the largest first. All of it has to come here for that. Throws an
  /// [ApiException], a [SaveRefused] or a [FileSystemException].
  Future<List<WorldFile>> filesOf(Save save) =>
      _withSave(save, (file) => filesOfSave(file));

  /// Unpacks a save into a new folder in [parent], and answers with its path. Throws the same,
  /// and a [SaveFolderException].
  Future<String> saveElsewhere(
    Save save, {
    required String name,
    required String parent,
  }) => _withSave(save, (file) async {
    final usable = name.replaceAll(
      RegExp(r'[^\p{L}\p{N} _-]', unicode: true),
      ' ',
    );
    final short = String.fromCharCodes(usable.trim().runes.take(40)).trim();
    String two(int number) => '$number'.padLeft(2, '0');
    final at = save.madeAt;
    final first =
        '${short.isEmpty ? 'World' : short} ${at.year}-${two(at.month)}-'
        '${two(at.day)} ${two(at.hour)}.${two(at.minute)}';
    var folder = p.join(parent, first);
    for (
      var i = 2;
      FileSystemEntity.typeSync(folder, followLinks: false) !=
          FileSystemEntityType.notFound;
      i++
    ) {
      folder = p.join(parent, '$first ($i)');
    }
    await unpackSave(file, folder, rules: await places.rules);
    return folder;
  });

  Future<T> _withSave<T>(Save save, Future<T> Function(File file) use) async {
    final file = await _fileFor('look ${save.id}');
    try {
      await _api.downloadFile(save.fileId, file, size: save.size);
      if (!await _isWhole(file, save.sha256)) {
        throw const SaveRefused(SaveProblem.damaged);
      }
      return await use(file);
    } finally {
      await _drop(file);
    }
  }

  // How each step works.

  /// Runs one step with a world. While there is another, nothing new begins.
  Future<void> _run(
    String worldId,
    WorldStep step,
    Future<void> Function(WorldWork work) act,
  ) async {
    if (_work.containsKey(worldId) || _isDisposed) return;
    final work = _work[worldId] = WorldWork._(step);
    _problems.remove(worldId);
    notifyListeners();
    WorldProblem? problem;
    try {
      await _load();
      _checkStop(work);
      await act(work);
    } on _Stopped {
      // The person knows why.
    } on _Trouble catch (trouble) {
      problem = trouble.problem;
    } on ApiException catch (error) {
      problem = WorldProblem(WorldTrouble.other, message: error.message);
    } on FileSystemException {
      problem = const WorldProblem(WorldTrouble.notWritten);
    } finally {
      _news?.cancel();
      _news = null;
      _work.remove(worldId);
      if (problem != null) _problems[worldId] = problem;
      if (!_isDisposed) notifyListeners();
    }
  }

  void _requireSpace(Save save, String folder) {
    final needed = save.size + save.unpackedSize;
    if (places.freeSpace(p.dirname(folder)) case final free?
        when free < needed) {
      throw _Trouble(
        WorldProblem(WorldTrouble.noSpace, size: needed, free: free),
      );
    }
  }

  /// Starts over with a save that did not arrive. Ends quietly if the world is not here any
  /// more.
  Future<void> _getAgain(String worldId, WorldWork work) async {
    final note = _noteOf(worldId);
    final WorldPage page;
    try {
      page = await _ask(work, () => _api.worlds.world(worldId));
    } on _Stopped {
      await _stopGetting(worldId, work);
      rethrow;
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) await _end(worldId);
      rethrow;
    }
    _changed(page);
    final save = page.newest;
    if (page.taken?.id != note.take || save == null) return _end(worldId);
    await _get(worldId, note, save, work);
  }

  Future<void> _get(
    String worldId,
    _Note note,
    Save save,
    WorldWork work,
  ) async {
    final file = await _fileFor(worldId);
    try {
      _requireSpace(save, note.folder!);
      work._size = save.size;
      await _ask(work, () async {
        _move(work, 0);
        await _api.downloadFile(
          save.fileId,
          file,
          size: save.size,
          onProgress: (received) {
            _checkStop(work);
            _move(work, received);
          },
        );
      });
      _checkStop(work);
      if (!await _isWhole(file, save.sha256)) {
        throw const _Trouble(WorldProblem(WorldTrouble.damaged));
      }
      _checkStop(work);
      await unpackSave(file, note.folder!, rules: await places.rules);
      note
        ..trusted.add(save.madeBy)
        ..step = null;
      await _save();
      try {
        note.print = (await look(worldId)).print;
        await _save();
      } on Exception {
        // Then it counts as changed, and the person looks at it before it goes back.
      }
    } on _Stopped {
      await _stopGetting(worldId, work);
      rethrow;
    } on SaveRefused catch (refusal) {
      // Nobody else could unpack it either, so they can go back to an older one.
      await _leave(worldId, WorldWork._(WorldStep.leaving));
      throw _Trouble(
        WorldProblem(
          WorldTrouble.saveRefused,
          reason: refusal.problem,
          name: refusal.name,
          save: save,
        ),
      );
    } on SaveFolderException {
      throw const _Trouble(WorldProblem(WorldTrouble.folderGone));
    } finally {
      await _drop(file);
    }
  }

  /// Nobody waits for a world that someone did not want after all.
  Future<void> _stopGetting(String worldId, WorldWork work) async {
    if (_isDisposed) return;
    _noteOf(worldId).step = WorldStep.leaving;
    await _save();
    await _leave(worldId, WorldWork._(WorldStep.leaving));
  }

  Future<void> _leave(String worldId, WorldWork work) async {
    final note = _noteOf(worldId);
    final take = note.take;
    if (take == null) return _end(worldId);
    note.step = WorldStep.leaving;
    await _save();
    try {
      _changed(
        await _ask(work, () => _api.worlds.giveBack(worldId, take: take)),
      );
    } on ApiException catch (error) {
      // It is no longer theirs, and that was the point.
      if (!_isOver(error)) rethrow;
    }
    await _end(worldId);
  }

  static bool _isOver(ApiException error) => const {
    ApiProblem.worldReleased,
    ApiProblem.notFound,
  }.contains(error.problem);

  Future<void> _send(String worldId, WorldStep step, String words) =>
      _run(worldId, step, (work) async {
        final note = _noteOf(worldId);
        final folder = note.folder;
        if (folder == null) throw const SaveFolderException();
        final PackedSave packed;
        try {
          packed = await packSave(
            folder,
            await _fileFor(worldId),
            rules: await places.rules,
          );
        } on SaveFolderException {
          throw const _Trouble(WorldProblem(WorldTrouble.folderGone));
        } on EmptyFolder {
          throw const _Trouble(WorldProblem(WorldTrouble.emptyFolder));
        } on FolderBusy {
          throw const _Trouble(WorldProblem(WorldTrouble.busy));
        } on SaveRefused catch (refusal) {
          throw _Trouble(
            WorldProblem(
              WorldTrouble.cantSend,
              reason: refusal.problem,
              name: refusal.name,
            ),
          );
        }
        note
          ..step = step
          ..words = words
          ..sum = packed.sha256
          ..size = packed.size;
        await _save();
        await _sendPacked(worldId, note, step, work);
      });

  Future<void> _sendPacked(
    String worldId,
    _Note note,
    WorldStep step,
    WorldWork work,
  ) async {
    final file = await _fileFor(worldId);
    final isCopy = step == WorldStep.copying;
    final _Note(:take, base: buildsOn, :words, :sum, :size) = note;
    var tries = 0;
    String? fileId;
    try {
      if (sum == null || size == null || !await _isWhole(file, sum)) {
        // The person still has the world, and can send it again.
        throw const _Trouble(
          WorldProblem(
            WorldTrouble.other,
            message: 'The save was not sent. Your files are safe.',
          ),
        );
      }
      work._size = size;
      final page = await _ask(work, () async {
        // The answer to the last try can have been lost after the server took it.
        if (tries++ > 0) {
          if (await _arrived(worldId, note, isCopy: isCopy) case final page?) {
            return page;
          }
        }
        if (fileId case final old?) await _api.cancelFile(old).catchError(_no);
        _move(work, 0);
        final id = fileId = await _api.worlds.announce(
          worldId,
          size: size,
          sha256: sum,
        );
        await _api.uploadFile(id, size, _partsOf(file, work));
        _checkStop(work);
        return isCopy
            ? _api.worlds.keepCopy(
                worldId,
                fileId: id,
                buildsOn: buildsOn,
                words: words,
              )
            : _api.worlds.giveBack(
                worldId,
                take: take ?? '',
                fileId: id,
                buildsOn: buildsOn,
                words: words,
              );
      });
      _changed(page);
      await _end(worldId, isGiven: true);
    } on ApiException catch (error) {
      if (!isCopy && _isOver(error)) {
        final page = await _arrived(
          worldId,
          note,
          isCopy: false,
        ).then((page) => page, onError: (Object _) => null);
        if (page != null) {
          _changed(page);
          return _end(worldId, isGiven: true);
        }
      }
      await _forgetPacked(note);
      switch (error.problem) {
        case ApiProblem.saveTooLarge:
          throw _Trouble(
            WorldProblem(WorldTrouble.tooLargeForServer, size: size),
          );
        case ApiProblem.worldReleased || ApiProblem.saveOutdated when !isCopy:
          _changed(await _api.worlds.world(worldId));
          throw const _Trouble(WorldProblem(WorldTrouble.released));
        default:
          rethrow;
      }
    } on _Stopped {
      if (!_isDisposed) {
        await _forgetPacked(note);
        if (fileId case final id?) {
          unawaited(_api.cancelFile(id).catchError(_no));
        }
      }
      rethrow;
    } on _Trouble {
      await _forgetPacked(note);
      rethrow;
    } finally {
      // What the app was sending when it closed is still needed.
      if (!_isDisposed) await _drop(file);
    }
  }

  static void _no(Object _) {}

  /// The world, if it already has what this computer was sending.
  Future<WorldPage?> _arrived(
    String worldId,
    _Note note, {
    required bool isCopy,
  }) async {
    final page = await _api.worlds.world(worldId);
    // The same files make the same save each time, so an older one could look like it.
    if (!isCopy && page.taken != null && page.taken!.id == note.take) {
      return null;
    }
    final there = isCopy ? page.copies : page.saves;
    return there.any((save) => save.sha256 == note.sum && save.madeBy == _me)
        ? page
        : null;
  }

  Stream<List<int>> _partsOf(File file, WorldWork work) {
    var sent = 0;
    return file.openRead().map((part) {
      _checkStop(work);
      _move(work, sent += part.length);
      return part;
    });
  }

  Future<void> _forgetPacked(_Note note) {
    note
      ..step = null
      ..words = ''
      ..sum = null
      ..size = null;
    return _save();
  }

  /// This computer no longer has the world. Its folder stays known.
  Future<void> _end(String worldId, {bool isGiven = false}) {
    final note = _noteOf(worldId)..take = null;
    if (isGiven) note.base = null;
    return _forgetPacked(note);
  }

  /// Asks until there is an answer that counts.
  Future<T> _ask<T>(WorldWork work, Future<T> Function() ask) async {
    var refusals = 0;
    for (var tries = 0; ; tries++) {
      _checkStop(work);
      try {
        final answer = await ask();
        _wait(work, false);
        return answer;
      } on ApiException catch (error) {
        switch (error.problem) {
          case ApiProblem.offline || ApiProblem.notReady || ApiProblem.notNull9:
            _wait(work, true);
          case ApiProblem.tooFast:
            break;
          case ApiProblem.refused when ++refusals < 3:
            break;
          default:
            rethrow;
        }
      }
      final time = Duration(seconds: min(30, 2 << min(tries, 4)));
      await Future.any([
        (_pause ?? Future<void>.delayed)(time),
        work._stopped.future,
      ]);
    }
  }

  void _wait(WorldWork work, bool isWaiting) {
    if (work._isWaiting == isWaiting) return;
    work._isWaiting = isWaiting;
    if (!_isDisposed) notifyListeners();
  }

  void _checkStop(WorldWork work) {
    if (_isDisposed || work.isStopping) throw const _Stopped();
  }

  Timer? _news;

  /// Tells of it a few times a second.
  void _move(WorldWork work, int done) {
    work
      .._done = done
      .._isWaiting = false;
    _news ??= Timer(const Duration(milliseconds: 200), () {
      _news = null;
      if (!_isDisposed) notifyListeners();
    });
  }

  // What stays on the disk.

  _Note _noteOf(String worldId) => _notes[worldId] ??= _Note();

  Future<void>? _loading;
  Future<void> _load() => _loading ??= () async {
    try {
      final json = jsonDecode(await (await _listFile()).readAsString()) as Json;
      for (final MapEntry(:key, :value) in json.entries) {
        _notes.putIfAbsent(key, () => _Note.fromJson(value! as Json));
      }
    } on Object {
      // There is none yet, or nobody can read it. The person picks the folders again.
    }
  }();

  String _key(String what) => '${sha256.convert(utf8.encode('$_owner $what'))}';

  Future<File> _listFile() async =>
      File(p.join((await places.stateFolder()).path, '${_key('')}.json'));

  Future<File> _fileFor(String what) async =>
      File(p.join((await places.stateFolder()).path, '${_key(what)}.zip'));

  Future<void> _saved = Future.value();

  /// Writes one after the other, and never leaves half of it.
  Future<void> _save() {
    final text = jsonEncode({
      for (final MapEntry(:key, :value) in _notes.entries) key: value.toJson(),
    });
    return _saved = _saved.then((_) async {
      try {
        final file = await _listFile();
        final next = File('${file.path}.new');
        await next.writeAsString(text, flush: true);
        await next.rename(file.path);
      } on FileSystemException {
        // It works until the app closes.
      }
    });
  }

  static Future<bool> _isWhole(File file, String sum) {
    final path = file.path;
    return Isolate.run(() async {
      try {
        return '${await sha256.bind(File(path).openRead()).first}' == sum;
      } on FileSystemException {
        return false;
      }
    });
  }

  static Future<void> _drop(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // There is none.
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final work in _work.values) {
      if (!work.isStopping) work._stopped.complete();
    }
    _news?.cancel();
    super.dispose();
  }
}

/// Gives everything below it the shared worlds of this computer.
class WorldsScope extends InheritedNotifier<WorldTransfers> {
  /// [worlds] is null on a phone, where no game keeps a world in a folder.
  const WorldsScope({
    super.key,
    required WorldTransfers? worlds,
    required super.child,
  }) : super(notifier: worlds);

  static WorldTransfers? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorldsScope>()?.notifier;
}
