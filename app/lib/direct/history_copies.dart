import 'dart:convert';
import 'dart:io';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import 'direct_messages.dart';
import 'history_files.dart';
import 'line_sync.dart';
import 'synced_direct.dart';

/// Copies the older messages from one device of the person to another. The library packs and
/// checks them, and this moves the sealed file. `docs/direct-messages.md` says how, under
/// "History on a new device".
class HistoryCopies {
  HistoryCopies(this._direct);

  final SyncedDirect _direct;

  /// What follows the messages.
  late final files = HistoryFiles(
    _direct,
    onSent: (sessionId, files) =>
        _show(_out, _copy(sessionId, DirectCopyState.sent, files: files)),
    onTaken: _tookFiles,
  );

  /// The devices that the person hasn't said yes or no about, also after a restart.
  Set<String> _offers = {};
  static const _offersNote = 'copy_offers';

  /// What is going on, or was not put away yet, by the session of the other device.
  final Map<String, DirectCopy> _out = {}, _in = {};

  /// Copies that can't be used until the app starts again.
  final Set<int> _putOff = {};
  bool _isTaking = false;

  List<DirectCopy> get all {
    final approved = {
      for (final one in _direct.ownDevices)
        if (!one.isThis && one.state == OwnDeviceState.approved) one.sessionId,
    };
    return [
      ..._in.values,
      for (final one in _out.values)
        if (files.progress(one.sessionId) == null) one,
      for (final id in files.sending) _sendingFiles(id),
      for (final id in _offers)
        if (approved.contains(id) &&
            !_out.containsKey(id) &&
            files.progress(id) == null)
          _copy(id, DirectCopyState.offered),
    ];
  }

  DirectCopy _copy(
    String sessionId,
    DirectCopyState state, {
    double? part,
    int messages = 0,
    int files = 0,
    int filesDone = 0,
    bool isWaiting = false,
    String problem = '',
  }) => DirectCopy(
    sessionId: sessionId,
    name: _direct.nameOfOwn(sessionId),
    state: state,
    part: part,
    messages: messages,
    files: files,
    filesDone: filesDone,
    isWaiting: isWaiting,
    problem: problem,
  );

  DirectCopy _sendingFiles(String sessionId) {
    final progress = files.progress(sessionId)!;
    return _copy(
      sessionId,
      DirectCopyState.sendingFiles,
      part: progress.part,
      files: progress.files,
      filesDone: progress.done,
      isWaiting: progress.isWaiting,
    );
  }

  void _tookFiles(String sessionId, int files, {String? problem}) {
    final before = _in[sessionId];
    final all = files + (before?.files ?? 0);
    _show(
      _in,
      _copy(
        sessionId,
        problem == null
            ? DirectCopyState.received
            : DirectCopyState.filesFailed,
        messages: before?.messages ?? 0,
        files: all,
        problem: problem ?? '',
      ),
    );
  }

  void _show(Map<String, DirectCopy> where, DirectCopy copy) {
    where[copy.sessionId] = copy;
    _direct.chatChanged();
  }

  /// Says how far it is, but not for every few bytes.
  void Function(double part) _progress(
    Map<String, DirectCopy> where,
    String sessionId,
    DirectCopyState state,
  ) {
    var shown = -1;
    return (part) {
      // Whoever signs out must not wait for the rest.
      if (_direct.isClosed) throw ApiException.offline;
      final percent = (part * 100).floor();
      if (percent == shown) return;
      shown = percent;
      _show(where, _copy(sessionId, state, part: part));
    };
  }

  Future<void> open() async {
    final note = await _direct.store.note(name: _offersNote);
    _offers = {...?(note == null ? null : jsonDecode(note) as List)?.cast()};
    await files.open();
  }

  Future<void> _keepOffers() => _direct.store.setNote(
    name: _offersNote,
    text: _offers.isEmpty ? null : jsonEncode([..._offers]),
  );

  /// The person just let that device in, so they are asked, if there is anything to copy.
  Future<void> offer(String sessionId) async {
    if (!_direct.chats.any((chat) => chat.lastAt != null)) return;
    _offers.add(sessionId);
    await _keepOffers();
    _direct.chatChanged();
  }

  Future<void> close(DirectCopy copy) async {
    switch (copy.state) {
      case DirectCopyState.sending || DirectCopyState.receiving:
        return;
      case DirectCopyState.sendingFiles:
        await files.stop(copy.sessionId);
        _out.remove(copy.sessionId);
      case DirectCopyState.received ||
          DirectCopyState.failed ||
          DirectCopyState.filesFailed:
        _in.remove(copy.sessionId);
      case DirectCopyState.offered || DirectCopyState.sent:
        _out.remove(copy.sessionId);
        _offers.remove(copy.sessionId);
        await _keepOffers();
    }
    _direct.chatChanged();
  }

  Future<void> send(OwnDevice device, {required bool withFiles}) async {
    final id = device.sessionId;
    final own = _direct.ownLine?.id;
    if (own == null) throw ApiException.offline;
    if (_out.values.any((one) => one.state == DirectCopyState.sending)) {
      throw const ApiException(
        ApiProblem.refused,
        'A copy is on its way already. Wait until it is there.',
      );
    }
    if (_direct.ownDevices.any(
      (one) => one.state == OwnDeviceState.comparing,
    )) {
      throw const ApiException(
        ApiProblem.refused,
        'Another new device waits for you to compare its code. Do that first.',
      );
    }
    final identity = '${_direct.me}:$id';
    _show(_out, _copy(id, DirectCopyState.sending));
    try {
      final file = await _direct.sealedFiles.uploadSealed(
        own,
        (path) =>
            _direct.store.packHistory(own: own, other: identity, path: path),
        onProgress: _progress(_out, id, DirectCopyState.sending),
      );
      try {
        await _direct.store.sendHistory(
          own: own,
          other: identity,
          file: file,
          now: nowMs(),
        );
      } on MessageError {
        await _direct.deleteFiles([file.id]);
        rethrow;
      }
    } on Object {
      // The question comes back, if it was asked.
      _out.remove(id);
      _direct.chatChanged();
      rethrow;
    }
    // It is safe in the outbox now, and goes out by itself.
    _show(_out, _copy(id, DirectCopyState.sent));
    _direct.run(_direct.ownLine!.sync);
    if (_offers.remove(id)) await _keepOffers();
    if (withFiles) await files.start(id);
  }

  /// Takes in what waits for this device. Every line should have been read before.
  Future<void> take() async {
    final own = _direct.ownLine?.id;
    if (_isTaking || own == null || !_direct.isApproved) return;
    _isTaking = true;
    try {
      for (final copy in await _direct.store.copies(own: own)) {
        if (_direct.isClosed) return;
        if (!_putOff.contains(copy.number)) await _take(own, copy);
      }
    } finally {
      _isTaking = false;
    }
  }

  Future<void> _take(String own, HistoryCopy copy) async {
    final id = copy.from.split(':').last;
    Future<void> drop() async {
      await _direct.store.dropCopy(own: own, number: copy.number);
      await _direct.deleteFiles([copy.file.id]);
    }

    void failed(String problem, {bool isPutOff = false}) {
      if (isPutOff) _putOff.add(copy.number);
      _show(_in, _copy(id, DirectCopyState.failed, problem: problem));
    }

    _show(_in, _copy(id, DirectCopyState.receiving));
    final int messages;
    try {
      messages = await _direct.sealedFiles.withSealed(
        copy.file,
        (path) =>
            _direct.store.takeCopy(own: own, number: copy.number, path: path),
        onProgress: _progress(_in, id, DirectCopyState.receiving),
      );
    } on ApiException catch (error) {
      if (!isRefusal(error)) {
        // It begins again once there is a connection.
        _in.remove(id);
        _direct.chatChanged();
        rethrow;
      }
      if (error.problem == ApiProblem.notFound) {
        await drop();
        failed('It is not on the server any more. Copy them again.');
      } else {
        failed(error.message, isPutOff: true);
      }
      return;
    } on FileSystemException {
      return failed(_diskFull, isPutOff: true);
    } on MessageError catch (error) {
      switch (error) {
        case MessageError.newerApp:
          failed(
            'Your other device has a newer version of Null9. Update this one '
            'too.',
            isPutOff: true,
          );
        case MessageError.failed:
          failed(_diskFull, isPutOff: true);
        default:
          await drop();
          failed('It was damaged on the way. Copy them again.');
      }
      return;
    }
    // From here on it is safe in the file, whatever else goes wrong.
    _in.remove(id);
    if (messages > 0) {
      _in[id] = _copy(id, DirectCopyState.received, messages: messages);
    }
    try {
      await _direct.showCopied();
    } finally {
      await _direct.deleteFiles([copy.file.id]);
    }
  }

  static const _diskFull =
      'This device could not store them. Its disk may be full. Null9 tries '
      'again when it starts.';
}
