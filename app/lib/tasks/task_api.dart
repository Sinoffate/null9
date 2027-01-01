import '../api/models.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../api/null9_api.dart';
import 'task.dart';

/// Everything the app asks of a Null9 server about tasks.
///
/// Each call throws an [ApiException] when it does not work out.
abstract interface class TaskApi {
  /// The open tasks of a channel, the oldest first.
  Future<List<Task>> open(String channelId);

  /// Those that are done, or those before a `doneSeq`.
  Future<DoneTasks> done(String channelId, {int? before, int? limit});

  Future<TaskHistory> show(String taskId);

  /// The person's own open tasks, on all servers.
  Future<List<Task>> mine();

  Future<Task> make(
    String channelId, {
    required String title,
    String? messageId,
    String? assignedTo,
    DateTime? due,
  });

  /// Changes what is given, if nobody changed the task since [version]. Otherwise it fails
  /// with [ApiProblem.conflict]. Null in [assignedTo] or [due] empties the field.
  Future<Task> change(
    String taskId, {
    required int version,
    String? title,
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
  });

  /// Takes a task away for good, which only moderators can.
  Future<void> remove(String taskId);

  /// Says that the person has seen what they were given.
  Future<void> seen(String taskId);
}

class HttpTaskApi implements TaskApi {
  const HttpTaskApi(this._ask);

  final Ask _ask;

  static String? _dayOf(DateTime? day) => day == null
      ? null
      : DateTime.utc(
          day.year,
          day.month,
          day.day,
        ).toIso8601String().substring(0, 10);

  static List<Task> _tasks(Json json) => listOf(json['tasks'], Task.fromJson);

  @override
  Future<List<Task>> open(String channelId) =>
      readAnswer(_ask('GET', '/channels/$channelId/tasks'), _tasks);

  @override
  Future<DoneTasks> done(String channelId, {int? before, int? limit}) =>
      readAnswer(
        _ask(
          'GET',
          '/channels/$channelId/tasks/done',
          query: {'before': ?before?.toString(), 'limit': ?limit?.toString()},
        ),
        (json) => (tasks: _tasks(json), hasMore: json['has_more'] as bool),
      );

  @override
  Future<TaskHistory> show(String taskId) => readAnswer(
    _ask('GET', '/tasks/$taskId'),
    (json) => (
      task: Task.fromJson(json),
      history: listOf(json['history'], TaskChange.fromJson),
    ),
  );

  @override
  Future<List<Task>> mine() => readAnswer(_ask('GET', '/me/tasks'), _tasks);

  @override
  Future<Task> make(
    String channelId, {
    required String title,
    String? messageId,
    String? assignedTo,
    DateTime? due,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/tasks',
      body: {
        'title': title,
        'message_id': ?messageId,
        'assigned_to': ?assignedTo,
        'due': ?_dayOf(due),
      },
    ),
    Task.fromJson,
  );

  @override
  Future<Task> change(
    String taskId, {
    required int version,
    String? title,
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
  }) => readAnswer(
    _ask(
      'PATCH',
      '/tasks/$taskId',
      body: {
        'version': version,
        'title': ?title,
        if (assignedTo case (final id,)?) 'assigned_to': id,
        if (due case (final day,)?) 'due': _dayOf(day),
        'done': ?isDone,
      },
    ),
    Task.fromJson,
  );

  @override
  Future<void> remove(String taskId) => _ask('DELETE', '/tasks/$taskId');

  @override
  Future<void> seen(String taskId) => _ask('PUT', '/tasks/$taskId/seen');
}
