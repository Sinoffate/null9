import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'ai_machine.dart';
import 'models.dart';

/// What the server answers about the AI of its host. Every request can throw an [ApiException].
abstract interface class AiApi {
  /// Lets people ask it in a channel, or ends that.
  Future<void> allow(String channelId, {required bool allowed});

  /// The questions that wait in a channel, and whether the model answered last time.
  Future<({bool answers, List<AiWaiting> questions})> now(String channelId);

  /// How many answers would go with these messages.
  Future<int> answersOf(String channelId, List<String> messageIds);

  /// Asks the same question again, after there was no answer.
  Future<void> askAgain(String messageId);

  /// Takes a question out of the line, or drops its answer.
  Future<void> stop(String messageId);

  /// The messages that an answer was given, by id and number, the oldest first.
  Future<List<({String id, int seq})>> given(String answerId);

  /// How the model does, for the people who run the machine. Null from a server that is too
  /// old to say.
  Future<AiMachine?> onMachine();

  /// Sends the model a fixed question. The answer comes with [onMachine].
  Future<void> test();
}

class HttpAiApi implements AiApi {
  const HttpAiApi(this._ask);

  final Ask _ask;

  @override
  Future<void> allow(String channelId, {required bool allowed}) =>
      _ask('PUT', '/channels/$channelId/ai', body: {'allowed': allowed});

  @override
  Future<({bool answers, List<AiWaiting> questions})> now(String channelId) =>
      readAnswer(
        _ask('GET', '/channels/$channelId/ai'),
        (json) => (
          answers: json['answers'] as bool,
          questions: listOf(json['questions'], AiWaiting.fromJson),
        ),
      );

  @override
  Future<int> answersOf(String channelId, List<String> messageIds) =>
      readAnswer(
        _ask(
          'POST',
          '/channels/$channelId/ai/answers',
          body: {'message_ids': messageIds},
        ),
        (json) => json['count'] as int,
      );

  @override
  Future<void> askAgain(String messageId) =>
      _ask('POST', '/messages/$messageId/ask');

  @override
  Future<void> stop(String messageId) =>
      _ask('DELETE', '/messages/$messageId/ask');

  @override
  Future<List<({String id, int seq})>> given(String answerId) => readAnswer(
    _ask('GET', '/messages/$answerId/given'),
    (json) => listOf(
      json['messages'],
      (one) => (id: one['id'] as String, seq: one['seq'] as int),
    ),
  );

  @override
  Future<AiMachine?> onMachine() async {
    try {
      return await readAnswer(_ask('GET', '/ai'), AiMachine.fromJson);
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<void> test() => _ask('POST', '/ai/test');
}
