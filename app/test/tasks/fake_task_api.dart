import 'dart:async';

import 'package:null9/api/null9_api.dart';
import 'package:null9/tasks/task.dart';
import 'package:null9/tasks/task_api.dart';

import '../fake_null9_api.dart';

/// Keeps tasks as the server does, and notes each request in the log of the whole fake.
class FakeTaskApi implements TaskApi {
  FakeTaskApi(this._server);

  final FakeNull9Api _server;

  /// By id, in the order they were made.
  final Map<String, Task> all = {};
  final Map<String, List<TaskChange>> changes = {};

  /// Thrown by every request about tasks while it is set.
  ApiException? failure;

  /// Makes the next task, and then loses the answer.
  bool losesNextAnswer = false;

  /// Holds back every answer to a change until it completes.
  Completer<void>? holdChanges;
  int pageSize = 50;
  int _count = 0;
  int _doneSeq = 0;

  void _note(String what) {
    _server.check(what);
    if (failure case final failure?) throw failure;
  }

  String _nameOf(String id) =>
      _server.memberList.firstWhere((member) => member.id == id).displayName;

  /// Someone makes a task. The person who runs the test does by default.
  Task add(
    String title, {
    String channelId = 'netcode',
    String? by,
    String? messageId,
    String? assignedTo,
    DateTime? due,
    bool isNew = false,
    bool isMessageDeleted = false,
  }) {
    final who = by ?? _server.account.id;
    final task = Task(
      id: 't${++_count}',
      serverId: 's1',
      channelId: channelId,
      version: 1,
      title: title,
      madeAt: DateTime(2026, 12, 1, 12, _count),
      messageId: messageId,
      isMessageDeleted: isMessageDeleted,
      assignedTo: assignedTo,
      assignedToName: assignedTo == null ? null : _nameOf(assignedTo),
      isNew: isNew,
      due: due,
    );
    _remember(task.id, TaskStep.made, who);
    if (assignedTo != null) _remember(task.id, TaskStep.given, who, assignedTo);
    return all[task.id] = task;
  }

  void _remember(String id, TaskStep step, String by, [String? person]) =>
      (changes[id] ??= []).add(
        TaskChange(
          step: step,
          at: DateTime.now(),
          by: by,
          byName: _nameOf(by),
          personId: person,
          personName: person == null ? null : _nameOf(person),
        ),
      );

  /// Changes a task as [by], as another person or device may do meanwhile.
  Task edit(
    String id, {
    required String by,
    String? title,
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
    bool? isNew,
  }) {
    final old = all[id]!;
    final person = assignedTo == null ? old.assignedTo : assignedTo.$1;
    if (title != null) _remember(id, TaskStep.title, by);
    if (due != null) _remember(id, TaskStep.due, by);
    if (assignedTo != null) {
      _remember(
        id,
        person == null ? TaskStep.freed : TaskStep.given,
        by,
        person,
      );
    }
    if (isDone case final isDone? when isDone != old.isDone) {
      _remember(id, isDone ? TaskStep.done : TaskStep.reopened, by);
    }
    final done = isDone ?? old.isDone;
    return all[id] = Task(
      id: id,
      serverId: old.serverId,
      channelId: old.channelId,
      version: old.version + 1,
      title: title ?? old.title,
      madeAt: old.madeAt,
      messageId: old.messageId,
      isMessageDeleted: old.isMessageDeleted,
      assignedTo: person,
      assignedToName: person == null ? null : _nameOf(person),
      isNew:
          isNew ??
          (assignedTo == null
              ? old.isNew && !done
              : person == _server.account.id && by != person),
      due: due == null ? old.due : due.$1,
      doneAt: done ? old.doneAt ?? DateTime.now() : null,
      doneSeq: done ? old.doneSeq ?? ++_doneSeq : null,
    );
  }

  Task _find(String id) =>
      all[id] ?? (throw const ApiException(ApiProblem.notFound, 'Not found.'));

  @override
  Future<List<Task>> open(String channelId) async {
    _note('open tasks $channelId');
    return [
      for (final task in all.values)
        if (task.channelId == channelId && !task.isDone) task,
    ];
  }

  @override
  Future<DoneTasks> done(String channelId, {int? before, int? limit}) async {
    _note('done tasks $channelId');
    final done = [
      for (final task in all.values)
        if (task.channelId == channelId && task.isDone)
          if (before == null || task.doneSeq! < before) task,
    ]..sort((a, b) => b.doneSeq!.compareTo(a.doneSeq!));
    final size = limit ?? pageSize;
    return (tasks: done.take(size).toList(), hasMore: done.length > size);
  }

  @override
  Future<TaskHistory> show(String taskId) async {
    _note('task $taskId');
    return (task: _find(taskId), history: [...?changes[taskId]]);
  }

  @override
  Future<List<Task>> mine() async {
    _note('my tasks');
    return [
      for (final task in all.values)
        if (task.assignedTo == _server.account.id && !task.isDone) task,
    ];
  }

  @override
  Future<Task> make(
    String channelId, {
    required String title,
    String? messageId,
    String? assignedTo,
    DateTime? due,
  }) async {
    _note('make task $title');
    final made = add(
      title,
      channelId: channelId,
      messageId: messageId,
      assignedTo: assignedTo,
      due: due,
    );
    if (losesNextAnswer) {
      losesNextAnswer = false;
      throw ApiException.offline;
    }
    return made;
  }

  @override
  Future<Task> change(
    String taskId, {
    required int version,
    String? title,
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
  }) async {
    _note('change task $taskId');
    await holdChanges?.future;
    if (_find(taskId).version != version) {
      throw const ApiException(ApiProblem.conflict, 'Someone just changed it.');
    }
    return edit(
      taskId,
      by: _server.account.id,
      title: title,
      assignedTo: assignedTo,
      due: due,
      isDone: isDone,
    );
  }

  @override
  Future<void> remove(String taskId) async {
    _note('remove task $taskId');
    _find(taskId);
    all.remove(taskId);
  }

  @override
  Future<void> seen(String taskId) async {
    _note('seen task $taskId');
    final old = _find(taskId);
    all[taskId] = Task(
      id: old.id,
      serverId: old.serverId,
      channelId: old.channelId,
      version: old.version,
      title: old.title,
      madeAt: old.madeAt,
      messageId: old.messageId,
      assignedTo: old.assignedTo,
      assignedToName: old.assignedToName,
      due: old.due,
    );
  }
}
