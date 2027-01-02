import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/picture_words/outgoing_words.dart';

void main() {
  /// What was asked to be read, and the answers.
  late List<Uint8List> asked;
  late List<Completer<String>> answers;
  late WordsReader reader;
  setUp(() {
    asked = [];
    answers = [];
    reader = WordsReader((file) {
      asked.add(file);
      answers.add(Completer());
      return answers.last.future;
    });
  });

  OutgoingFile file(List<List<int>> parts) => OutgoingFile(
    name: 'a.png',
    size: 3,
    open: () => Stream.fromIterable(parts),
  );

  test('reads exactly the bytes that are sent', () async {
    final words = OutgoingWords(
      reader,
      file([
        [1, 2],
        [3],
      ]),
    );
    expect(words.isReading, isTrue);
    await pumpEventQueue();
    expect(asked.single, [1, 2, 3]);
    answers.single.complete('Route test\nRetry');
    await words.settled;
    expect(words.isReading, isFalse);
    expect(words.text, 'Route test\nRetry');
    expect(words.count, 3);
    expect(words.toSend, 'Route test\nRetry');
  });

  test('takes the words out and puts them back', () async {
    final words = OutgoingWords(reader, file([]));
    var news = 0;
    words.addListener(() => news++);
    await pumpEventQueue();
    answers.single.complete('Retry');
    await words.settled;
    expect(news, 1);
    words.areOut = true;
    expect(words.toSend, '');
    words.areOut = false;
    expect(words.toSend, 'Retry');
    expect(news, 3);
  });

  test('reads one picture after another', () async {
    final first = OutgoingWords(reader, file([]));
    OutgoingWords(reader, file([]));
    await pumpEventQueue();
    expect(asked, hasLength(1));
    answers.first.complete('');
    await first.settled;
    await pumpEventQueue();
    expect(asked, hasLength(2));
  });

  test('has no words from a file that can not be read', () async {
    final words = OutgoingWords(
      reader,
      OutgoingFile(
        name: 'a.png',
        size: 1,
        open: () => Stream.error(const FileSystemException('gone')),
      ),
    );
    await words.settled;
    expect(asked, isEmpty);
    expect(words.toSend, '');
  });

  test('keeps to it once it gave up', () async {
    final words = OutgoingWords(reader, file([]));
    final waiting = OutgoingWords(reader, file([]));
    await pumpEventQueue();
    words.giveUp();
    waiting.giveUp();
    expect(words.isReading, isFalse);
    await words.settled;
    answers.single.complete('late');
    await pumpEventQueue();
    expect(words.toSend, '');
    expect(asked, hasLength(1));
  });
}
