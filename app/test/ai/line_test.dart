import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/ai/ai_line.dart';
import 'package:null9/ai/models.dart';

import '../fake_null9_api.dart';
import 'fake_ai_api.dart';

class _SlowAi extends FakeAiApi {
  _SlowAi() : super(FakeNull9Api());

  final asked = <(String, Completer<List<AiWaiting>>)>[];

  @override
  Future<({bool answers, List<AiWaiting> questions})> now(String channelId) {
    final questions = Completer<List<AiWaiting>>();
    asked.add((channelId, questions));
    return questions.future.then((all) => (answers: true, questions: all));
  }
}

const _one = AiWaiting(questionId: 'q', ahead: 1);
const _none = AiWaiting(questionId: 'q');

void main() {
  late _SlowAi ai;
  late AiLine line;
  setUp(() {
    ai = _SlowAi();
    line = AiLine(ai);
  });
  tearDown(() => line.dispose());

  test('an answer from before the news is not used', () async {
    line
      ..show('a')
      ..hear('a', const [_none]);
    ai.asked.single.$2.complete(const [_one]);
    await pumpEventQueue();
    expect(line.find('a', 'q'), _none);
  });

  test('news of another channel leave an answer alone', () async {
    line
      ..show('a')
      ..show('b')
      ..hear('b', const []);
    ai.asked.first.$2.complete(const [_one]);
    await pumpEventQueue();
    expect(line.find('a', 'q'), _one);
  });

  test('asks again after a lost connection, only for what is shown', () {
    line
      ..show('a')
      ..show('a')
      ..show('b')
      ..hide('b')
      ..hide('a');
    ai.asked.clear();
    line.reconnected();
    expect([for (final (channel, _) in ai.asked) channel], ['a']);
    line.hide('a');
    ai.asked.clear();
    line
      ..reconnected()
      ..hear('a', const [_one]);
    expect(ai.asked, isEmpty);
    expect(line.find('a', 'q'), isNull);
  });
}
