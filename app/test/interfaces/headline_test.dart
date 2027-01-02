import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/interfaces/front_page/headline.dart';
import 'package:null9/times/moment.dart';

Message _message(
  String body, {
  String id = 'm1',
  bool isDeleted = false,
  List<SharedFile> files = const [],
}) => Message(
  id: id,
  channelId: 'c1',
  seq: 1,
  authorId: 'tess',
  authorName: 'Tess',
  body: body,
  nonce: id,
  createdAt: DateTime(2026, 12, 26, 14),
  isDeleted: isDeleted,
  files: files,
);

SharedFile _file(String name) => SharedFile(id: name, name: name, size: 10);

String _quote(String body) =>
    headlineOf(_message(body), (id) => id == 'mako' ? 'Mako' : id);

void main() {
  test('a headline has the words of the message and no others', () {
    for (final words in [
      'No gap at all.',
      'it does NOT work???',
      'the server is down, says who',
      '東京でテスト',
    ]) {
      expect(_quote(words), words);
    }
    expect(_quote('two\n  lines'), 'two lines');
  });

  test('a headline says a time in the words it is given', () {
    final message = _message(
      'at ${writeMoment(DateTime.utc(2027, 1, 2, 17))}!',
    );
    String name(String id) => id;
    expect(headlineOf(message, name), 'at 2 January 2027, 17:00 UTC!');
    expect(
      headlineOf(message, name, timeInWords: (moment) => 'day ${moment.day}'),
      'at day 2!',
    );
  });

  test('a poll is quoted by its question', () {
    final message = Message(
      id: 'm1',
      channelId: 'c1',
      seq: 1,
      authorId: 'tess',
      authorName: 'Tess',
      body: 'When?\n\n- Now\n- Later\n\nUpdate Null9 to vote.',
      nonce: 'm1',
      createdAt: DateTime(2026, 12, 26, 14),
      poll: Poll(
        question: 'When?',
        several: false,
        endsAt: DateTime(2026, 12, 27),
        voters: 0,
        answers: const [
          PollAnswer(text: 'Now'),
          PollAnswer(text: 'Later'),
        ],
      ),
    );
    expect(headlineOf(message, (id) => id), 'When?');
  });

  test('a headline tells no spoiler', () {
    String name(String id) => id;
    final message = _message('**so** ||the ghost|| did');
    expect(headlineOf(message, name), 'so ||the ghost|| did');
    expect(headlineOf(message, name, hasSpoilers: true), 'so [Spoiler] did');
    const file = SharedFile(
      id: 'f',
      name: 'ghost.png',
      size: 10,
      spoiler: (width: 4, height: 3),
    );
    final picture = _message('', files: [file]);
    expect(headlineOf(picture, name, hasSpoilers: true), '[Spoiler]');
    expect(pictureIn([picture]), isNotNull);
    expect(pictureIn([picture], hasSpoilers: true), isNull);
  });

  test('the signs that format a message are not part of its words', () {
    expect(_quote('this is **perfect**'), 'this is perfect');
    expect(_quote('waits `800 ms` first'), 'waits 800 ms first');
    expect(_quote('- one\n- two'), 'one two');
  });

  test('a long one is cut after a whole word, and says so', () {
    final long = List.filled(40, 'word').join(' ');
    final cut = _quote(long);
    expect(cut, endsWith('word…'));
    expect(cut.length, lessThanOrEqualTo(longestHeadline + 1));
    expect(long, startsWith(cut.substring(0, cut.length - 1)));
    final just = 'a' * longestHeadline;
    expect(_quote(just), just);
  });

  test('a long one without spaces is cut between letters', () {
    expect(_quote('😀' * 200), '${'😀' * longestHeadline}…');
  });

  test('files are quoted by their names', () {
    expect(
      headlineOf(
        _message('', files: [_file('a.png'), _file('b.txt')]),
        (id) => id,
      ),
      'a.png, b.txt',
    );
  });

  test('the newest is the last one that has words and is not deleted', () {
    final first = _message('first');
    expect(
      newestIn([first, _message('gone', id: 'm2', isDeleted: true)]),
      same(first),
    );
    expect(newestIn([_message('gone', isDeleted: true)]), isNull);
    expect(newestIn(const []), isNull);
  });

  test('the picture is the newest one of a message that is not deleted', () {
    final messages = [
      _message('', files: [_file('old.png')]),
      _message('', id: 'm2', files: [_file('new.png'), _file('notes.txt')]),
      _message('', id: 'm3', isDeleted: true, files: [_file('gone.png')]),
    ];
    final found = pictureIn(messages)!;
    expect(found.file.name, 'new.png');
    expect(found.message.id, 'm2');
    expect(pictureIn([_message('no picture')]), isNull);
  });
}
