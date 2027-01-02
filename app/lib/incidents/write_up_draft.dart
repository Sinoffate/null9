import 'dart:io';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_saver.dart';
import '../random_id.dart';
import '../state/session.dart';
import '../tasks/task_fields.dart';
import 'incident.dart';
import 'write_up.dart';

/// Something that is left to do once it works again.
class LeftTask {
  LeftTask(this.title, this.person);

  final String title;

  /// Null for nobody.
  TaskPerson person;
  bool isMade = false;

  /// Whether the server may have made it, and only the answer got lost.
  bool mayBeMade = false;
}

/// What did not work out.
enum WriteUpStep { message, tasks, file, end, over }

class WriteUpProblem implements Exception {
  const WriteUpProblem(this.step, this.message);

  final WriteUpStep step;
  final String message;
}

/// A write-up that is not done yet, and how far it came. It is only on this device.
class WriteUpDraft {
  var _nonce = randomId();
  String text = '';

  /// Where it goes. Null until someone picks a channel.
  String? channelId;
  final List<LeftTask> tasks = [];

  /// When it worked again, as the last try said.
  DateTime? endedAt;
  Message? _posted;

  /// Whether the server may have the message, and only the answer got lost.
  bool _mayBePosted = false;

  /// Whether it lies on this device as a file.
  bool isSaved = false;

  bool get isPosted => _posted != null;

  /// Whether it is too late to post it in another channel.
  bool get isSettled => isPosted || _mayBePosted;

  /// Posts it, makes the tasks, and ends [incident] last. Each step that worked is not done
  /// again the next time. Posts nothing if someone else ended it. Throws a [WriteUpProblem].
  Future<void> post(Session session, Channel channel, Incident incident) async {
    final to = channelId!;
    final look = isPosted ? WriteUpStep.end : WriteUpStep.message;
    final isOver = await _try(look, () async {
      final timeline = await session.api.incidents.show(incident.id);
      final other = session.endedByOther(timeline);
      // Another device of this person may have done it too.
      if (other != null || timeline.incident.isOver && !isPosted) {
        throw _tooLate(other);
      }
      if (timeline.incident.isOver) return true;
      await _forgetDeleted(session);
      return false;
    });
    final message = await _try(
      WriteUpStep.message,
      () async =>
          isOver ? _posted! : await _send(session, to, channel.topic, incident),
    );
    await _try(WriteUpStep.tasks, () => _makeTasks(session, to, message.id));
    if (!isOver) await end(session, incident);
  }

  WriteUpProblem _tooLate(String? other) => WriteUpProblem(
    WriteUpStep.over,
    '${other ?? 'You'} already said that it works again',
  );

  /// A moderator can delete the message between two tries.
  Future<void> _forgetDeleted(Session session) async {
    final message = _posted;
    if (message == null) return;
    try {
      if (!(await session.api.message(message.id)).isDeleted) return;
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.notFound) rethrow;
    }
    _startOver();
  }

  void _startOver() {
    _posted = null;
    _mayBePosted = false;
    // The old one would bring the deleted message back to us.
    _nonce = randomId();
  }

  Future<Message> _send(
    Session session,
    String to,
    String line,
    Incident incident,
  ) async {
    final body = writeUpBody(
      line: line,
      beganAt: incident.beganAt,
      endedAt: endedAt = DateTime.now(),
      text: text.trim(),
    );
    var message = _posted;
    if (message == null) {
      try {
        message = await session.api.send(to, body: body, nonce: _nonce);
        if (message.isDeleted) {
          _startOver();
          message = await session.api.send(to, body: body, nonce: _nonce);
        }
      } on ApiException catch (error) {
        _mayBePosted = error.problem == ApiProblem.offline;
        rethrow;
      }
      _posted = message;
    }
    // It went out with an earlier text.
    if (message.body != body) {
      _posted = message = await session.api.edit(message.id, body);
    }
    return message;
  }

  Future<void> _makeTasks(Session session, String to, String messageId) async {
    for (final task in tasks) {
      if (task.isMade) continue;
      if (task.mayBeMade) {
        final open = await session.api.tasks.open(to);
        task
          ..isMade = open.any(
            (one) => one.messageId == messageId && one.title == task.title,
          )
          ..mayBeMade = false;
        if (task.isMade) continue;
      }
      try {
        await session.tasks.make(
          to,
          title: task.title,
          messageId: messageId,
          assignedTo: task.person?.id,
        );
        task.isMade = true;
      } on ApiException catch (error) {
        task.mayBeMade = error.problem == ApiProblem.offline;
        rethrow;
      }
    }
  }

  /// Saves it as a file, which only this device makes, and ends [incident] then. False if
  /// the person picked no place. Throws a [WriteUpProblem].
  Future<bool> save(
    Session session,
    Channel channel,
    IncidentTimeline timeline,
    FileSaver saver, {
    required bool has24Hours,
  }) async {
    final (:incident, :entries) = timeline;
    final line = channel.topic;
    final file = writeUpFile(
      line: line,
      beganAt: incident.beganAt,
      endedAt: incident.endedAt ?? DateTime.now(),
      inCharge: incident.inChargeName,
      text: text.trim(),
      entries: entries,
      tasks: [
        for (final task in tasks)
          (title: task.title, person: task.person?.name),
      ],
      nameOf: session.nameOf,
      has24Hours: has24Hours,
    );
    try {
      final isSaved = await saver.save(
        writeUpFileName(line, incident.beganAt),
        (place) => place.writeAsString(file),
      );
      if (!isSaved) return false;
    } on FileSystemException {
      throw const WriteUpProblem(
        WriteUpStep.file,
        'Pick another place, or look whether there is room.',
      );
    }
    isSaved = true;
    await endSaved(session, incident);
    return true;
  }

  /// Ends [incident], with the message if it was posted. Throws a [WriteUpProblem].
  Future<void> end(Session session, Incident incident) async {
    final other = await _end(session, incident);
    if (other != null) throw _tooLate(other);
  }

  /// The same once there is a file. It does no harm if someone else was faster.
  Future<void> endSaved(Session session, Incident incident) async {
    await _try(WriteUpStep.end, () => _forgetDeleted(session));
    await _end(session, incident);
  }

  Future<String?> _end(Session session, Incident incident) => _try(
    WriteUpStep.end,
    () => session.endIncident(incident.id, writeUpId: _posted?.id),
  );

  Future<T> _try<T>(WriteUpStep step, Future<T> Function() what) async {
    try {
      return await what();
    } on ApiException catch (error) {
      throw WriteUpProblem(step, error.message);
    }
  }
}
