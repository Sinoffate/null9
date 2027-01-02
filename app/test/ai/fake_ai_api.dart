import 'package:null9/ai/ai_api.dart';
import 'package:null9/ai/ai_machine.dart';
import 'package:null9/ai/models.dart';
import 'package:null9/api/null9_api.dart';

import '../fake_null9_api.dart';

/// The host's own AI, in memory.
class FakeAiApi implements AiApi {
  FakeAiApi(this._server);

  final FakeNull9Api _server;

  /// Thrown for every question while it is set.
  ApiException? refusal;
  bool answers = true;
  List<AiWaiting> waiting = const [];

  /// How many answers go with a message.
  int dependents = 0;
  List<({String id, int seq})> givenMessages = const [];

  /// Null for a server that is too old for it.
  AiMachine? machine;
  ApiException? machineFailure;

  @override
  Future<AiMachine?> onMachine() async {
    if (machineFailure case final failure?) throw failure;
    return machine;
  }

  @override
  Future<void> test() async => _server.check('test the ai');

  @override
  Future<void> allow(String channelId, {required bool allowed}) async =>
      _server.check('ai $channelId $allowed');

  @override
  Future<({bool answers, List<AiWaiting> questions})> now(
    String channelId,
  ) async => (answers: answers, questions: waiting);

  @override
  Future<int> answersOf(String channelId, List<String> messageIds) async {
    if (_server.failure case final failure?) throw failure;
    return dependents;
  }

  @override
  Future<void> askAgain(String messageId) async {
    _server.check('ask again $messageId');
    if (refusal case final refusal?) throw refusal;
  }

  @override
  Future<void> stop(String messageId) async =>
      _server.check('stop asking $messageId');

  @override
  Future<List<({String id, int seq})>> given(String answerId) async =>
      givenMessages;
}
