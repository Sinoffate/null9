import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/state/timeline.dart';
import 'package:null9/state/typing.dart';

import '../fake_null9_api.dart';

void main() {
  late List<Json> sent;
  late Typing typing;
  late Timeline channel;
  late Timeline other;
  var isShared = true;

  setUp(() {
    sent = [];
    isShared = true;
    typing = Typing(send: sent.add, isShared: () => isShared);
    channel = Timeline.channel(FakeNull9Api(), 'general');
    other = Timeline.channel(FakeNull9Api(), 'netcode');
  });

  Json told(String channelId, {required bool isTyping}) => {
    'type': 'typing',
    'channel_id': channelId,
    'typing': isTyping,
  };

  LiveTyping news(String userId, {bool isTyping = true, String? rootId}) =>
      LiveTyping(
        channelId: 'general',
        rootId: rootId,
        userId: userId,
        isTyping: isTyping,
      );

  group('others hear', () {
    test('at once, and then only now and again', () {
      fakeAsync((time) {
        for (var i = 0; i < 9; i++) {
          typing.typed(channel, isEmpty: false);
          time.elapse(const Duration(seconds: 1));
        }
        expect(sent, List.filled(3, told('general', isTyping: true)));
        // Nobody types any more, so nothing goes out by itself.
        time.elapse(const Duration(minutes: 1));
        expect(sent, hasLength(3));
      });
    });

    test('once that it stopped', () {
      typing
        ..stopped(channel)
        ..typed(channel, isEmpty: false)
        ..typed(channel, isEmpty: true)
        ..stopped(channel);
      expect(sent, [
        told('general', isTyping: true),
        told('general', isTyping: false),
      ]);
      // Starting again is news.
      typing.typed(channel, isEmpty: false);
      expect(sent.last, told('general', isTyping: true));
    });

    test('that someone went elsewhere', () {
      typing
        ..typed(channel, isEmpty: false)
        ..typed(other, isEmpty: false)
        // Closing the first one must not end the second.
        ..stopped(channel);
      expect(sent, [
        told('general', isTyping: true),
        told('general', isTyping: false),
        told('netcode', isTyping: true),
      ]);
    });

    test('nothing from someone who does not share it', () {
      isShared = false;
      typing
        ..typed(channel, isEmpty: false)
        ..stopped(channel);
      expect(sent, isEmpty);
    });
  });

  group('the others', () {
    test('are listed in the order they started, until they stop', () {
      var changes = 0;
      typing
        ..addListener(() => changes++)
        ..onNews(news('ben'))
        ..onNews(news('cy'))
        ..onNews(news('ben'))
        ..onNews(news('dee', rootId: 'root'));
      expect(typing.peopleIn(channel), ['ben', 'cy']);
      expect(typing.peopleIn(other), isEmpty);
      expect(changes, 3);
      typing
        ..onNews(news('ben', isTyping: false))
        ..onNews(news('ben', isTyping: false));
      expect(typing.peopleIn(channel), ['cy']);
      expect(changes, 4);
      typing.dispose();
    });

    test('go away without news', () {
      fakeAsync((time) {
        typing.onNews(news('ben'));
        time.elapse(const Duration(seconds: 7));
        typing.onNews(news('ben'));
        time.elapse(const Duration(seconds: 7));
        expect(typing.peopleIn(channel), ['ben']);
        time.elapse(const Duration(seconds: 1));
        expect(typing.peopleIn(channel), isEmpty);
      });
    });
  });
}
