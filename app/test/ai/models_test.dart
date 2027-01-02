import 'package:flutter_test/flutter_test.dart';
import 'package:null9/ai/models.dart';

void main() {
  test('takes @ai only as a word of its own', () {
    for (final text in ['@ai why?', 'so @AI, why', '(@ai)', 'x\n@ai', '@ai']) {
      expect(asksAi(text), isTrue, reason: text);
    }
    for (final text in ['', 'ai', '@aim', 'me@ai', '@ai_x', '@aiß', '9@ai']) {
      expect(asksAi(text), isFalse, reason: text);
    }
  });

  test('only people get the kind of a person', () {
    expect(MessageKind.read(null), MessageKind.person);
    expect(MessageKind.read('ai_answer'), MessageKind.aiAnswer);
    expect(MessageKind.read('ai_host_off'), MessageKind.aiNews);
    expect(MessageKind.read('game_news'), MessageKind.gameNews);
    expect(MessageKind.read('celebration'), MessageKind.celebration);
    expect(MessageKind.read('something new'), MessageKind.server);
  });
}
