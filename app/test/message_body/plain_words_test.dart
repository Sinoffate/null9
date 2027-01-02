import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/message_body/plain_words.dart';
import 'package:null9/tasks/task_words.dart' show titleFrom;
import 'package:null9/times/moment.dart';

void main() {
  String nameOf(String id) => id == 'bars' ? 'a||b' : 'Tess';

  test('names stand for mentions, and hidden words stay hidden', () {
    expect(
      plainWords('<@tess>: it is ||the ghost||', nameOf, triesLater: true),
      '@Tess: it is [Spoiler]',
    );
    expect(plainWords('||<@tess>||', null, triesLater: true), '[Spoiler]');
  });

  test('bars in a name end no spoiler', () {
    expect(
      plainWords('||<@bars> is the ghost||', nameOf, triesLater: true),
      '[Spoiler]',
    );
  });

  test('without the switch, bars are only text', () {
    final moment = DateTime.utc(2019, 3, 3, 20);
    expect(
      plainWords('||x|| ${writeMoment(moment)}', null, triesLater: false),
      '||x|| ${momentWords(moment)}',
    );
  });

  test('a hidden picture has no name', () {
    const open = SharedFile(id: 'f1', name: 'the-ghost.png', size: 9);
    const hidden = SharedFile(
      id: 'f2',
      name: 'the-ghost.png',
      size: 9,
      spoiler: (width: 4, height: 3),
    );
    expect(plainName(open, triesLater: true), 'the-ghost.png');
    expect(plainName(hidden, triesLater: true), '[Spoiler]');
    expect(plainName(hidden, triesLater: false), 'the-ghost.png');
  });

  test('a task made from a message does not tell what it hides', () {
    final message = Message(
      id: 'm1',
      channelId: 'c1',
      seq: 1,
      authorId: 'tess',
      authorName: 'Tess',
      body: 'Watch ||the <@bars>\nepisode|| soon',
      nonce: 'm1',
      createdAt: DateTime(2026),
    );
    expect(titleFrom(message, nameOf), 'Watch [Spoiler] soon');
  });
}
