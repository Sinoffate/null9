import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import 'direct_api.dart';
import 'direct_messages.dart';
import 'line_sync.dart';
import 'synced_direct.dart';

/// A code from the library, until it is turned on or thrown away.
class ShownBackupCode implements NewBackupCode {
  final code = BackupCode();

  @override
  late final String text = code.text();

  @override
  bool isGroup(int place, String typed) =>
      code.isGroup(place: place, typed: typed);

  @override
  void dispose() => code.dispose();
}

/// Keeps the locked backup on the server up to date, and brings it back. The library seals
/// and opens everything, and this moves the sealed files. `docs/direct-messages.md` says how,
/// under "The locked backup".
class LockedBackup {
  LockedBackup(this._direct, this._api);

  final SyncedDirect _direct;
  final Null9Api _api;

  /// Something is added at most this often. Only tests change it.
  static var every = const Duration(hours: 1);

  /// Set while the next upload has to hold everything, because the code is new.
  static const _wholeNote = 'backup_whole';

  /// Whether this device could open the backup on the server: with its own key, or with a
  /// code that was typed. Without the key, it then needs a new code.
  static const _openedNote = 'backup_opened';
  static const _byKey = 'key', _byCode = 'code';

  /// When something was last added, and what the person was asked already.
  static const _lastNote = 'backup_last';
  static const _askedNote = 'backup_asked';

  /// The version that the person deleted, while the server may still have it.
  static const _deletedNote = 'backup_deleted';

  MessageStore get _store => _direct.store;
  String get _own => _direct.ownLine?.id ?? (throw ApiException.offline);

  ServerBackup? _server;
  DirectBackupState _state = DirectBackupState.unknown;
  bool _wasOpened = false;

  /// Whether the server has at most the backup of an older code, which this one replaces.
  bool _isBeingMade = false;
  String? _asked;
  bool _isPutOff = false;
  double? _part;
  String _problem = '';

  Timer? _next;
  Future<void>? _running;

  DirectBackup get now => DirectBackup(
    state: _state,
    updatedAt: _isBeingMade ? null : _server?.updatedAt,
    size: _isBeingMade ? 0 : _server?.size ?? 0,
    part: _part,
    problem: _problem,
    wasOpened: _wasOpened,
    asks: _asks,
  );

  bool get _asks => switch (_state) {
    DirectBackupState.off =>
      _asked == null &&
          _direct.chats.any(
            (chat) => chat.state == DirectState.open && chat.lastAt != null,
          ),
    DirectBackupState.needsNewCode => !_isPutOff,
    // A device that the person just let in gets the key from the other one.
    DirectBackupState.locked =>
      _asked != '${_server?.version}' &&
          !_direct.ownDevices.any(
            (one) => !one.isThis && one.state == OwnDeviceState.approved,
          ),
    DirectBackupState.unknown || DirectBackupState.on => false,
  };

  Future<void> open() async => _asked = await _store.note(name: _askedNote);

  Future<void> _note(String name, [String? text]) =>
      _store.setNote(name: name, text: text);

  /// One thing after another, because all of it goes by the same index.
  Future<T> _alone<T>(Future<T> Function() work) {
    final before = _running;
    final result = before == null ? work() : before.then((_) => work());
    late final Future<void> running;
    running = result.then((_) {}, onError: (_) {}).whenComplete(() {
      if (_running == running) _running = null;
    });
    _running = running;
    return result;
  }

  /// Looks again soon. Not at once, because whoever turns it off on another device first
  /// says so, and then deletes it.
  void hasChanged() {
    _isPutOff = false;
    _plan(const Duration(seconds: 3));
  }

  void _plan(Duration wait) {
    _next?.cancel();
    _next = _direct.after(wait, () => _direct.run(update));
  }

  /// Finds out how things are, and adds what is missing if it is time for that.
  Future<void> update() => _alone(() async {
    if (_direct.isClosed || !_direct.isApproved || _direct.ownLine == null) {
      return;
    }
    await _finishDeleting();
    final isWhole = await _look();
    // Another device may be making a new one just now.
    if (_state != DirectBackupState.on) return _plan(every);
    final last = int.tryParse(await _store.note(name: _lastNote) ?? '') ?? 0;
    // A clock that was wrong must not stop it for long.
    final since = Duration(milliseconds: nowMs() - last);
    if (!isWhole && !since.isNegative && since < every) {
      return _plan(every - since);
    }
    try {
      await _add();
      _problem = '';
      await _note(_lastNote, '${nowMs()}');
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
      _problem = error.message;
    } on FileSystemException {
      _problem =
          'This device could not get the backup ready. Its disk may be full.';
    } on MessageError catch (error) {
      switch (error) {
        // Another device made a new code meanwhile, or is about to.
        case MessageError.wrongKey:
          await _look();
        case MessageError.newerApp:
          _problem = 'The backup was made by a newer version of Null9. Update this one.';
        case MessageError.tooLarge:
          _problem = 'The backup is too large. Make a new code to begin again.';
        default:
          _problem = 'This device could not add to the backup.';
      }
    } finally {
      _direct.chatChanged();
    }
    _plan(every);
  });

  /// Asks the server. Answers whether the next upload has to hold everything.
  Future<bool> _look() async {
    final hasKey = await _store.hasBackup(own: _own);
    final server = _server = await _direct.api.backup();
    var isWhole = await _store.note(name: _wholeNote) != null;
    if (isWhole && !hasKey) {
      await _note(_wholeNote);
      isWhole = false;
    }
    _isBeingMade = isWhole;
    if (server == null) await _note(_openedNote);
    if (hasKey && !isWhole && server != null && await _opens(server)) {
      await _note(_openedNote, _byKey);
    }
    final opened = await _store.note(name: _openedNote);
    _wasOpened = opened == _byCode;
    final canOpen = isWhole || server == null || opened == _byKey;
    _state = switch (server) {
      _ when hasKey && canOpen => DirectBackupState.on,
      null => DirectBackupState.off,
      _ when opened != null => DirectBackupState.needsNewCode,
      _ => DirectBackupState.locked,
    };
    _direct.chatChanged();
    return isWhole;
  }

  Future<bool> _opens(ServerBackup server) async {
    try {
      await _store.backupParts(own: _own, index: server.index);
      return true;
    } on MessageError catch (error) {
      if (error != MessageError.wrongKey) return true;
      // It has another key than the one that this device used before.
      await _note(_openedNote);
      return false;
    }
  }

  Future<void> _add() async {
    for (var tries = 0; ; tries++) {
      try {
        return await _addOnce();
      } on ApiException catch (error) {
        // Another device was faster.
        if (error.problem != ApiProblem.stale || tries == 2) rethrow;
        _server = await _direct.api.backup();
      }
    }
  }

  Future<void> _addOnce() async {
    final server = _server;
    final isWhole = await _store.note(name: _wholeNote) != null;
    final index = isWhole ? null : server?.index;
    final plan = await _store.planBackup(own: _own, index: index);
    if (!isWhole && !plan.hasNew && plan.again.isEmpty) return;
    final sealed = await _direct.sealedFiles.withFolder((folder) async {
      final draft = await _store.packBackup(
        own: _own,
        index: index,
        old: await _load(folder, server, plan.again),
        folder: folder.path,
      );
      try {
        final parts = draft.parts();
        // A new code has to replace the old backup also when there is nothing to keep.
        if (parts.isEmpty && !isWhole) return null;
        final ids = [for (final part in parts) await _send(part)];
        // The person may have turned it off on another device since.
        await _direct.ownLine!.sync();
        return await _store.sealBackupIndex(own: _own, draft: draft, ids: ids);
      } finally {
        if (!draft.isDisposed) draft.dispose();
      }
    });
    if (sealed == null) return;
    await _direct.api.replaceBackup(sealed, replaces: server?.version ?? 0);
    await _note(_wholeNote);
    await _note(_openedNote, _byKey);
    _server = await _direct.api.backup();
    _isBeingMade = false;
  }

  /// The parts that are packed again. One that another device replaced meanwhile is left
  /// out, and the server then refuses the index as too old.
  Future<List<LoadedPart>> _load(
    Directory folder,
    ServerBackup? server,
    List<String> ids,
  ) async {
    if (server == null || ids.isEmpty) return const [];
    final loaded = <LoadedPart>[];
    for (final part in await _store.backupParts(
      own: _own,
      index: server.index,
    )) {
      if (!ids.contains(part.id)) continue;
      _checkOpen();
      final file = File(path.join(folder.path, part.id));
      await _api.downloadBackupPart(part.id, file, size: part.size);
      loaded.add(LoadedPart(id: part.id, path: file.path));
    }
    return loaded;
  }

  /// Whoever signs out must not wait for the rest.
  void _checkOpen() {
    if (_direct.isClosed) throw ApiException.offline;
  }

  Future<String> _send(DraftPart part) async {
    _checkOpen();
    final id = await _direct.api.announceBackupPart(part.size);
    await _api.uploadBackupPart(
      id,
      part.size,
      File(part.path).openRead().map((bytes) {
        _checkOpen();
        return bytes;
      }),
    );
    return id;
  }

  Future<void> turnOn(ShownBackupCode code) async {
    await _alone(() async {
      await _look();
      if (_state case DirectBackupState.locked) {
        throw const ApiException(
          ApiProblem.refused,
          'There is a backup already that this device can not open. Enter its '
          'code or delete it first.',
        );
      }
      await _note(_wholeNote, 'yes');
      await _store.turnOnBackup(own: _own, code: code.code, now: nowMs());
      await _setAsked('on');
      _state = DirectBackupState.on;
      _isBeingMade = true;
      _problem = '';
      _direct.chatChanged();
    });
    // The person's other devices get the key.
    _direct.run(_direct.ownLine!.sync);
    _direct.run(update);
  }

  Future<DirectRestored> restore(String? typed) => _alone(() async {
    if (!_direct.isCaughtUp) throw ApiException.offline;
    _showPart(0);
    try {
      for (var tries = 0; ; tries++) {
        try {
          return await _restoreOnce(typed);
        } on ApiException catch (error) {
          // Another device replaced a part meanwhile.
          if (error.problem != ApiProblem.notFound || tries == 2) rethrow;
        }
      }
    } on FileSystemException {
      throw const ApiException(
        ApiProblem.refused,
        'This device could not store them. Its disk may be full.',
      );
    } on MessageError catch (error) {
      throw ApiException(ApiProblem.refused, switch (error) {
        MessageError.wrongKey when typed != null =>
          "This code doesn't open the backup.",
        MessageError.wrongKey =>
          "This device can't open the backup. Enter its code.",
        MessageError.newerApp =>
          'The backup was made by a newer version of Null9. Update this one.',
        MessageError.damaged =>
          'A part of the backup is damaged, or someone changed it. What came '
              'back before it stays.',
        MessageError.failed =>
          'This device could not store them. Its disk may be full.',
        _ => 'That did not work. Try again.',
      });
    } finally {
      _part = null;
      _direct.chatChanged();
    }
  });

  void _showPart(double part) {
    if (_part != null && (part * 100).floor() == (_part! * 100).floor()) return;
    _part = part;
    _direct.chatChanged();
  }

  Future<DirectRestored> _restoreOnce(String? typed) async {
    final server = _server = await _direct.api.backup();
    if (server == null) {
      await _look();
      throw const ApiException(
        ApiProblem.refused,
        'There is no backup on the server any more.',
      );
    }
    final index = server.index;
    final parts = await _store.backupParts(
      own: _own,
      typed: typed,
      index: index,
    );
    final size = parts.fold(0, (sum, part) => sum + part.size);
    var loaded = 0;
    var messages = 0;
    int? newest;
    await _direct.sealedFiles.withFolder((folder) async {
      final file = File(path.join(folder.path, 'part'));
      for (final part in parts) {
        _checkOpen();
        await _api.downloadBackupPart(
          part.id,
          file,
          size: part.size,
          onProgress: (received) {
            _checkOpen();
            _showPart((loaded + received) / size);
          },
        );
        loaded += part.size;
        final taken = await _store.takeBackup(
          own: _own,
          typed: typed,
          index: index,
          part_: part.id,
          path: file.path,
        );
        messages += taken.messages;
        if (taken.newest case final sent? when sent > (newest ?? 0)) {
          newest = sent;
        }
      }
    });
    await _direct.showCopied();
    if (typed != null && !await _store.hasBackup(own: _own)) {
      await _note(_openedNote, _byCode);
    }
    await _look();
    return DirectRestored(
      messages: messages,
      newest: newest == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(newest!),
    );
  }

  /// Turns it off everywhere, and then deletes it.
  Future<void> delete() => _alone(() async {
    final server = await _direct.api.backup();
    if (server != null) await _note(_deletedNote, '${server.version}');
    await _store.turnOffBackup(own: _own, now: nowMs());
    await _note(_wholeNote);
    // First, or another device could begin a new one with the old key.
    await _direct.ownLine!.sync();
    await _finishDeleting();
    await _setAsked('off');
    _problem = '';
    await _look();
  });

  /// Deletes what the person deleted, if the connection broke before the server knew.
  Future<void> _finishDeleting() async {
    final version = await _store.note(name: _deletedNote);
    if (version == null) return;
    // A device may have made another one since.
    if ('${(await _direct.api.backup())?.version}' == version) {
      await _direct.api.deleteBackup();
    }
    await _note(_deletedNote);
  }

  Future<void> putOff() async {
    switch (_state) {
      case DirectBackupState.needsNewCode:
        _isPutOff = true;
      case DirectBackupState.locked:
        await _setAsked('${_server?.version}');
      case _:
        await _setAsked('off');
    }
    _direct.chatChanged();
  }

  Future<void> _setAsked(String what) => _note(_askedNote, _asked = what);

  /// This device has none of the keys from before.
  Future<void> startOver() async {
    for (final name in [_openedNote, _wholeNote, _lastNote, _askedNote]) {
      await _note(name);
    }
    _asked = null;
  }
}
