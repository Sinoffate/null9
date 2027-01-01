import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../api/models.dart' show Json;
import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import 'direct_messages.dart';
import 'line_sync.dart';
import 'synced_direct.dart';

/// Sends the files of older messages after a copy of those, and takes them in on the other
/// side. They go through the server as they are, sealed with the keys in the messages.
/// `docs/direct-messages.md` says how, under "History on a new device".
class HistoryFiles {
  HistoryFiles(this._direct, {required this._onSent, required this._onTaken});

  final SyncedDirect _direct;

  /// The server has everything that could be sent to [sessionId].
  final void Function(String sessionId, int files) _onSent;

  /// Another [files] came from [sessionId]. With a [problem], the rest did not.
  final void Function(String sessionId, int files, {String? problem}) _onTaken;

  /// How long to wait until looking for space again.
  static var every = const Duration(minutes: 1);

  /// How much may wait on the server at once, so that there is space for anything else that
  /// the person sends.
  static var most = 500 * 1000 * 1000;

  /// How many files one entry names, as in the interface, and about how much they have.
  static const _batch = 10;
  static const _batchSize = 50 * 1000 * 1000;

  /// By the session of the other device. Kept, so that it goes on after a restart.
  final _jobs = <String, _Job>{};
  static const _jobsNote = 'copied_files';

  /// Entries that can't be taken in until the app starts again.
  final _putOff = <int>{};

  Iterable<String> get sending => _jobs.keys;

  ({int files, int done, double part, bool isWaiting})? progress(
    String sessionId,
  ) {
    final job = _jobs[sessionId];
    if (job == null) return null;
    final done = job.total - job.left.length;
    return (
      files: job.total,
      done: done,
      part: job.total == 0 ? 1 : (done + job.part) / job.total,
      isWaiting: job.isWaiting,
    );
  }

  Future<void> open() async {
    final note = await _direct.store.note(name: _jobsNote);
    if (note == null) return;
    for (final MapEntry(:key, :value) in (jsonDecode(note) as Json).entries) {
      _jobs[key] = _Job.fromJson(value as Json);
    }
  }

  Future<void> _keep() => _direct.store.setNote(
    name: _jobsNote,
    text: _jobs.isEmpty ? null : jsonEncode(_jobs),
  );

  /// The files of messages that are on this device, the newest first.
  Future<List<SealedFile>> here() async {
    final kept = await _direct.sealedFiles.all();
    final seen = <String>{};
    return [
      for (final one in (await _direct.store.files()).reversed)
        // A message that still waits goes to every device by itself.
        if (one.from != null &&
            kept.contains(one.file.id) &&
            seen.add(one.file.id))
          one.file,
    ];
  }

  /// Sends everything that is [here] to one device. Call it after the copy of the messages.
  Future<void> start(String sessionId) async {
    final left = [for (final file in await here()) file.id];
    if (left.isEmpty) return;
    _jobs[sessionId] = _Job(left, total: left.length);
    await _keep();
    _direct.chatChanged();
    _direct.run(goOn);
  }

  /// Sends no more. What is on the server already still arrives.
  Future<void> stop(String sessionId) async {
    _jobs.remove(sessionId);
    await _keep();
  }

  bool _isSending = false;
  bool _sendsAgain = false;
  Timer? _next;

  /// Goes on with what is left. Every line should have been read before.
  Future<void> goOn() async {
    _sendsAgain = true;
    if (_isSending) return;
    _isSending = true;
    var waits = false;
    try {
      while (_sendsAgain && !_direct.isClosed) {
        _sendsAgain = false;
        waits = false;
        for (final MapEntry(:key, :value) in [..._jobs.entries]) {
          waits |= !await _send(key, value);
        }
      }
    } finally {
      _isSending = false;
    }
    _next?.cancel();
    if (waits) _next = _direct.after(every, () => _direct.run(goOn));
  }

  /// Answers whether nothing is left to do.
  Future<bool> _send(String sessionId, _Job job) async {
    bool isOver() => _direct.isClosed || _jobs[sessionId] != job;
    while (!isOver()) {
      final own = _direct.ownLine?.id;
      if (own == null || !_direct.isApproved) return false;
      final devices = _direct.ownDevices;
      if (!devices.any((one) => one.sessionId == sessionId)) {
        // Its sign-in ended.
        await stop(sessionId);
        _direct.chatChanged();
        return true;
      }
      if (job.left.isEmpty) {
        await stop(sessionId);
        _onSent(sessionId, job.total);
        return true;
      }
      // Nothing goes out while one could read along that nobody approved.
      if (!_direct.isOwn(sessionId) ||
          devices.any((one) => one.state == OwnDeviceState.comparing)) {
        return false;
      }
      final (batch, hasSpace) = await _upload(own, job, isOver, (
        uploaded,
      ) async {
        if (uploaded.isEmpty || _direct.isClosed) return;
        await _direct.store.sendCopiedFiles(
          own: own,
          other: '${_direct.me}:$sessionId',
          files: uploaded,
          now: nowMs(),
        );
        if (_jobs[sessionId] == job) await _keep();
        _direct.run(_direct.ownLine!.sync);
      });
      if (!hasSpace && !isOver()) {
        job.isWaiting = true;
        _direct.chatChanged();
        return false;
      }
      if (batch == 0 && !isOver()) await _keep();
    }
    return true;
  }

  /// Uploads the next few. [tell] gets those that are there, also if the connection breaks.
  /// Answers how many there are, and whether there is space for more.
  Future<(int, bool)> _upload(
    String own,
    _Job job,
    bool Function() isOver,
    Future<void> Function(List<CopiedFile> uploaded) tell,
  ) async {
    final uploaded = <CopiedFile>[];
    var size = 0;
    try {
      while (job.left.isNotEmpty &&
          uploaded.length < _batch &&
          size < _batchSize) {
        final id = job.left.first;
        final next = await _direct.sealedFiles.sizeOf(id);
        if (next == null) {
          // Its message was deleted meanwhile.
          job.skip(id);
          continue;
        }
        if (job.isTooMuch(next)) await _forgetTaken(job);
        if (isOver()) break;
        if (job.isTooMuch(next)) return (uploaded.length, false);
        try {
          final sentAs = await _direct.sealedFiles.sendAgain(
            own,
            id,
            onProgress: (part) {
              if (isOver()) throw ApiException.offline;
              job.isWaiting = false;
              _show(job, part);
            },
          );
          uploaded.add(CopiedFile(id: id, sentAs: sentAs));
          job.sent[sentAs] = next;
          size += next;
        } on ApiException catch (error) {
          switch (error.problem) {
            // No space, or too many at once.
            case ApiProblem.conflict || ApiProblem.tooFast:
              return (uploaded.length, false);
            case _ when !isRefusal(error):
              if (isOver()) break;
              rethrow;
            default:
              // The server takes no such file, so the new device says that it is missing.
              job.skip(id);
          }
        } on FileSystemException {
          // It can't be read here either.
          job.skip(id);
        }
        if (isOver()) break;
        job.left.remove(id);
        _show(job, 0);
      }
      return (uploaded.length, true);
    } finally {
      await tell(uploaded);
    }
  }

  int _shown = -1;

  /// Says how far it is, but not for every few bytes.
  void _show(_Job job, double part) {
    job.part = part;
    if (job.left.isEmpty) return;
    final percent = ((job.total - job.left.length + part) * 100 / job.total)
        .floor();
    if (percent == _shown) return;
    _shown = percent;
    _direct.chatChanged();
  }

  /// Finds out what the other device deleted from the server, because it has it.
  Future<void> _forgetTaken(_Job job) async {
    for (final id in [...job.sent.keys]) {
      if (!await _direct.hasFile(id)) job.sent.remove(id);
    }
  }

  bool _isTaking = false;
  bool _takesAgain = false;

  /// Takes in what waits for this device.
  Future<void> take() async {
    final own = _direct.ownLine?.id;
    if (own == null || !_direct.isApproved) return;
    _takesAgain = true;
    if (_isTaking) return;
    _isTaking = true;
    try {
      while (_takesAgain && !_direct.isClosed) {
        _takesAgain = false;
        // Their messages say whose they are, and have the keys.
        if ((await _direct.store.copies(own: own)).isNotEmpty) return;
        for (final some in await _direct.store.copiedFiles(own: own)) {
          if (_direct.isClosed) return;
          if (!_putOff.contains(some.number)) await _take(own, some);
        }
      }
    } finally {
      _isTaking = false;
    }
  }

  Future<void> _take(String own, CopiedFiles some) async {
    final from = some.from.split(':').last;
    final known = await _direct.store.files();
    for (final one in some.files) {
      if (await _direct.sealedFiles.has(one.id)) continue;
      // Without a message there is no key, and nobody could ever open or delete it.
      for (final message in known.where((it) => it.file.id == one.id)) {
        try {
          await _direct.files.bringCopied(message.file, one.sentAs);
          _onTaken(from, 1);
          break;
        } on ApiException catch (error) {
          // It is damaged, or not there any more. The message says that it is missing.
          if (!isRefusal(error)) rethrow;
        } on FileSystemException {
          _putOff.add(some.number);
          return _onTaken(
            from,
            0,
            problem:
                'This device could not store them. Its disk may be full. Null9 '
                'tries again when it starts.',
          );
        }
      }
    }
    await _direct.store.dropCopy(own: own, number: some.number);
    await _direct.deleteFiles([for (final one in some.files) one.sentAs]);
  }
}

/// What one device still gets.
class _Job {
  _Job(this.left, {required this.total, Map<String, int>? sent})
    : sent = sent ?? {};

  factory _Job.fromJson(Json json) => _Job(
    (json['left'] as List).cast<String>().toList(),
    total: json['total'] as int,
    sent: (json['sent'] as Json).cast<String, int>(),
  );

  /// The next one first.
  final List<String> left;

  /// With those that the server has or had.
  int total;

  /// The size of each that may still wait on the server, by its id there.
  final Map<String, int> sent;

  /// How much of the next one is there.
  double part = 0;

  /// Whether it waits until there is space on the server.
  bool isWaiting = false;

  /// Leaves one out that can't be sent.
  void skip(String id) {
    if (left.remove(id)) total--;
  }

  /// One always fits, however large it is.
  bool isTooMuch(int next) =>
      sent.isNotEmpty &&
      sent.values.fold(next, (sum, size) => sum + size) > HistoryFiles.most;

  Json toJson() => {'left': left, 'total': total, 'sent': sent};
}
