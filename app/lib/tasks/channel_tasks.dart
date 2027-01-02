import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'task.dart';
import 'task_api.dart';

/// Someone else changed the same thing about a task a moment before.
class TaskChanged implements Exception {
  const TaskChanged(this.now, {this.byName});

  /// How the task is now.
  final Task now;

  /// Who changed it, if the server said.
  final String? byName;
}

/// Which task changed, and where it is.
typedef ChangedTask = ({String channelId, String taskId});

/// The tasks of a channel at one moment.
@immutable
class TaskList {
  const TaskList(this.open, {required this.hasDone});

  /// The oldest first.
  final List<Task> open;

  /// Whether any task is done here.
  final bool hasDone;

  /// Whether the channel ever had a task.
  bool get isUsed => open.isNotEmpty || hasDone;

  /// The open task that was made from a message.
  Task? of(String messageId) =>
      open.where((task) => task.messageId == messageId).firstOrNull;
}

/// The tasks of the channels on screen, kept up to date.
class ChannelTasks extends ChangeNotifier {
  ChannelTasks(this._api);

  final TaskApi _api;

  final Map<String, TaskList> _known = {};

  /// The channel whose open tasks someone looks at, so that nothing has to tell them.
  String? listed;

  List<Task>? _mine;
  bool _showsMine = false;
  bool _hasMineFailed = false;
  bool _isLoadingMine = false;
  bool _isMineStale = false;
  Timer? _mineLater;

  /// How many places show the tasks of a channel.
  final Map<String, int> _shown = {};
  final Set<String> _failed = {};
  final Set<String> _loading = {};
  final Set<String> _stale = {};
  final Map<String, Timer> _later = {};
  final _changes = StreamController<ChangedTask?>.broadcast();
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 5);

  /// Null until the server said so.
  TaskList? of(String? channelId) => _known[channelId];

  /// The person's own open tasks on all servers, the oldest first. Null until the server
  /// said so.
  List<Task>? get mine => _mine;

  /// Whether the last try to load [mine] did not work out. The next one comes by itself.
  bool get hasMineFailed => _hasMineFailed;

  /// Whether the person looks at a list that has a new task of theirs in [channelId].
  bool isListed(String channelId) => _showsMine || listed == channelId;

  /// Loads [mine] and keeps it up to date until [hideMine].
  void showMine() {
    _showsMine = true;
    unawaited(loadMine());
  }

  void hideMine() {
    _showsMine = false;
    _mineLater?.cancel();
  }

  Future<void> loadMine() async {
    _mineLater?.cancel();
    _isMineStale = true;
    if (_isLoadingMine) return;
    _isLoadingMine = true;
    while (_isMineStale && _showsMine) {
      _isMineStale = false;
      try {
        final mine = await _api.mine();
        if (_isDisposed) return;
        _mine = mine;
        _hasMineFailed = false;
      } on ApiException catch (error) {
        if (_isDisposed) return;
        if (!error.isPassing) _mine = null;
        _hasMineFailed = true;
      }
      notifyListeners();
    }
    _isLoadingMine = false;
    if (_hasMineFailed && _showsMine) _mineLater = Timer(_pause, loadMine);
  }

  void _missMine() {
    if (_showsMine) unawaited(loadMine());
  }

  /// Whether the last try did not work out. The next one comes by itself.
  bool hasFailed(String channelId) => _failed.contains(channelId);

  /// The tasks that changed. Null stands for changes that nobody named.
  Stream<ChangedTask?> get changes => _changes.stream;

  /// Loads the tasks of a channel, and keeps them up to date until [hide].
  void show(String channelId) {
    _shown[channelId] = (_shown[channelId] ?? 0) + 1;
    if (!_known.containsKey(channelId) || _stale.contains(channelId)) {
      unawaited(load(channelId));
    }
  }

  void hide(String channelId) {
    final left = _shown[channelId]! - 1;
    if (left > 0) {
      _shown[channelId] = left;
      return;
    }
    _shown.remove(channelId);
    _later.remove(channelId)?.cancel();
  }

  /// To call when the server says that a task changed.
  void changed(String channelId, String taskId) {
    _changes.add((channelId: channelId, taskId: taskId));
    _miss(channelId);
    _missMine();
  }

  /// To call when any task may have changed.
  void missed() {
    _changes.add(null);
    final all = {..._known.keys, ..._loading, ..._shown.keys};
    all.forEach(_miss);
    _missMine();
  }

  void _miss(String channelId) {
    _stale.add(channelId);
    if (_shown.containsKey(channelId)) unawaited(load(channelId));
  }

  /// To call when a channel is gone, or the person can no longer see it.
  void forget(Iterable<String> channelIds) => channelIds.forEach(_known.remove);

  Future<void> load(String channelId) async {
    _later.remove(channelId)?.cancel();
    // The one that is running starts over, as its answer may be from before.
    if (!_loading.add(channelId)) {
      _stale.add(channelId);
      return;
    }
    do {
      _stale.remove(channelId);
      try {
        final (open, done) = await (
          _api.open(channelId),
          _api.done(channelId, limit: 1),
        ).wait;
        if (_isDisposed) return;
        _known[channelId] = TaskList(open, hasDone: done.tasks.isNotEmpty);
        _failed.remove(channelId);
      } on ParallelWaitError<Object?, (AsyncError?, AsyncError?)> catch (
        error
      ) {
        if (_isDisposed) return;
        final problem = (error.errors.$1 ?? error.errors.$2)!.error;
        // Otherwise the person may no longer be allowed to see them.
        if (problem is! ApiException || !problem.isPassing) {
          _known.remove(channelId);
        }
        _failed.add(channelId);
      }
      notifyListeners();
    } while (_stale.contains(channelId) && _shown.containsKey(channelId));
    _loading.remove(channelId);
    if (_failed.contains(channelId) && _shown.containsKey(channelId)) {
      _later[channelId] = Timer(_pause, () => load(channelId));
    }
  }

  /// Makes a task. Throws an [ApiException].
  Future<Task> make(
    String channelId, {
    required String title,
    String? messageId,
    String? assignedTo,
    DateTime? due,
  }) async {
    final made = await _api.make(
      channelId,
      title: title,
      messageId: messageId,
      assignedTo: assignedTo,
      due: due,
    );
    _noticed(made);
    return made;
  }

  /// Changes [task] as the person sees it. Other changes that came in between stay, and if
  /// one of them was about the same thing, this throws [TaskChanged] and changes nothing.
  /// Throws an [ApiException] for everything else.
  Future<Task> change(
    Task task, {
    String? title,
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
  }) async {
    var from = task;
    while (true) {
      try {
        final changed = await _api.change(
          task.id,
          version: from.version,
          title: title,
          assignedTo: assignedTo,
          due: due,
          isDone: isDone,
        );
        _noticed(changed);
        return changed;
      } on ApiException catch (error) {
        if (error.problem != ApiProblem.conflict) rethrow;
        final (task: now, :history) = await _api.show(task.id);
        _noticed(now);
        // Something else was wrong with it.
        if (now.version == from.version) rethrow;
        final isSettled =
            (title == null || title == now.title) &&
            (assignedTo == null || assignedTo.$1 == now.assignedTo) &&
            (due == null || due.$1 == now.due) &&
            (isDone == null || isDone == now.isDone);
        if (isSettled) return now;
        final touched = {
          if (title != null && now.title != task.title) TaskStep.title,
          if (assignedTo != null && now.assignedTo != task.assignedTo) ...[
            TaskStep.given,
            TaskStep.freed,
          ],
          if (due != null && now.due != task.due) TaskStep.due,
          if (now.isDone != task.isDone) ...[TaskStep.done, TaskStep.reopened],
        };
        if (touched.isNotEmpty) {
          final last = history
              .where((change) => touched.contains(change.step))
              .lastOrNull;
          throw TaskChanged(now, byName: last?.byName);
        }
        from = now;
      }
    }
  }

  /// Deletes [task] for everyone. One that is gone already is no problem. Throws an
  /// [ApiException] for everything else.
  Future<void> remove(Task task) async {
    try {
      await _api.remove(task.id);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.notFound) rethrow;
    }
    _noticed(task);
  }

  void _noticed(Task task) {
    if (!_isDisposed) changed(task.channelId, task.id);
  }

  Future<TaskHistory> history(String taskId) => _api.show(taskId);

  Future<DoneTasks> done(String channelId, {int? before}) =>
      _api.done(channelId, before: before);

  /// To call when the person saw a task on any of their devices. No task changes with that.
  void wasSeen(String taskId) {
    _missMine();
    for (final MapEntry(key: channelId, value: tasks)
        in _known.entries.toList()) {
      if (tasks.open.any((task) => task.id == taskId && task.isNew)) {
        _miss(channelId);
      }
    }
  }

  final Set<String> _saidSeen = {};

  /// Tells the server that the person has seen [task], if it is new for them.
  Future<void> see(Task task) async {
    if (!task.isNew || !_saidSeen.add('${task.id} ${task.version}')) return;
    try {
      await _api.seen(task.id);
    } on ApiException {
      _saidSeen.remove('${task.id} ${task.version}');
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _mineLater?.cancel();
    for (final timer in _later.values) {
      timer.cancel();
    }
    unawaited(_changes.close());
    super.dispose();
  }
}
