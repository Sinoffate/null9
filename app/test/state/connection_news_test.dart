import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/state/connection_news.dart';

const _measured = CallDetails(
  ping: Duration(milliseconds: 42),
  sent: VoiceWay(kbps: 64, lost: 0.0124, jitter: Duration(milliseconds: 3)),
  received: VoiceWay(kbps: 128),
  held: Duration(milliseconds: 40),
  codec: 'opus',
);

void main() {
  testWidgets('says its numbers now and then, and nothing else', (
    tester,
  ) async {
    final said = <Object?>[];
    final news = ConnectionNews(said.add);
    news.measured('lounge', const CallDetails());
    expect(said, isEmpty);
    for (var second = 0; second < 6; second++) {
      news.measured('lounge', _measured);
      await tester.pump(const Duration(seconds: 1));
    }
    final message = {
      'type': 'connection',
      'channel_id': 'lounge',
      'ping': 40,
      'lost_sent': 1,
    };
    expect(said, [message, message]);
    // Another call, or a server that has forgotten it, hears of it at once.
    news.measured('workshop', _measured);
    expect(said.last, {...message, 'channel_id': 'workshop'});
    news
      ..reconnected()
      ..measured('workshop', _measured);
    expect(said, hasLength(4));
    news.dispose();
  });

  test('reads what another app said', () {
    final details = ConnectionNews.read({'ping': 300, 'lost_received': 3});
    expect(details.ping, const Duration(milliseconds: 300));
    expect(details.sent.lost, isNull);
    expect(details.received.lost, 0.03);
    expect(details.problem, CallProblem.lossReceived);
  });
}
