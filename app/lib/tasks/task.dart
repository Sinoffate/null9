import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The most characters that the text of a task can have.
const longestTask = 200;

/// Something that a channel wants done.
@immutable
class Task {
  const Task({
    required this.id,
    required this.serverId,
    required this.channelId,
    required this.version,
    required this.title,
    required this.madeAt,
    this.messageId,
    this.isMessageDeleted = false,
    this.assignedTo,
    this.assignedToName,
    this.isNew = false,
    this.due,
    this.doneAt,
    this.doneSeq,
  });

  Task.fromJson(Json json)
    : id = json['id'] as String,
      serverId = json['server_id'] as String,
      channelId = json['channel_id'] as String,
      version = json['version'] as int,
      title = json['title'] as String,
      messageId = json['message_id'] as String?,
      isMessageDeleted = json['message_deleted'] as bool,
      madeAt = DateTime.parse(json['made_at'] as String).toLocal(),
      assignedTo = json['assigned_to'] as String?,
      assignedToName = json['assigned_to_name'] as String?,
      isNew = json['is_new'] as bool,
      due = switch (json['due']) {
        // A day has no time, so it is the same one everywhere.
        final String day => DateTime.parse(day),
        _ => null,
      },
      doneAt = switch (json['done_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      },
      doneSeq = json['done_seq'] as int?;

  final String id;
  final String serverId;
  final String channelId;

  /// Goes up with every change. The server refuses a change to an older one.
  final int version;

  /// As untrusted as a message. Empty if its words went with their message or account.
  final String title;
  final DateTime madeAt;

  /// The message it was made from, if that is still there.
  final String? messageId;
  final bool isMessageDeleted;

  /// Null if nobody has it.
  final String? assignedTo;
  final String? assignedToName;

  /// Whether this person was given it and has not seen it yet.
  final bool isNew;

  /// A day without a time.
  final DateTime? due;
  final DateTime? doneAt;

  /// Orders those that are done. Null for the others.
  final int? doneSeq;

  bool get isDone => doneAt != null;
}

/// What can happen to a task.
enum TaskStep {
  made,
  title,
  due,
  given,
  freed,

  /// Whoever had it left the server.
  left,
  done,
  reopened,
}

/// One line of what happened to a task.
@immutable
class TaskChange {
  const TaskChange({
    required this.step,
    required this.at,
    this.by,
    this.byName,
    this.personId,
    this.personName,
  });

  TaskChange.fromJson(Json json)
    : step = TaskStep.values.asNameMap()[json['what']],
      at = DateTime.parse(json['changed_at'] as String).toLocal(),
      by = json['changed_by'] as String?,
      byName = json['changed_by_name'] as String?,
      personId = json['person_id'] as String?,
      personName = json['person_name'] as String?;

  /// Null for something that this version of the app does not know.
  final TaskStep? step;
  final DateTime at;
  final String? by;
  final String? byName;

  /// Who was given the task, or left with it.
  final String? personId;
  final String? personName;
}

/// A task with what happened to it, the oldest change first.
typedef TaskHistory = ({Task task, List<TaskChange> history});

/// Some of the tasks that are done, the last one first.
typedef DoneTasks = ({List<Task> tasks, bool hasMore});
