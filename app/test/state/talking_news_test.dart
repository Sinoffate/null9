import 'package:flutter_test/flutter_test.dart';
import 'package:null9/state/talking_news.dart';

void main() {
  testWidgets('says it again while someone goes on, and then no more', (
    tester,
  ) async {
    final said = <Object?>[];
    final news = TalkingNews((message) => said.add(message['talking']));
    news.talkIn('lounge');
    await tester.pump(const Duration(seconds: 9));
    expect(said, [true, true, true]);
    news.talkIn(null);
    await tester.pump(const Duration(seconds: 9));
    expect(said, [true, true, true, false]);
    news.dispose();
  });
}
