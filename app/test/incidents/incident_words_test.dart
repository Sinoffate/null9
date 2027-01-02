import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/incidents/incident_words.dart';
import 'package:null9/incidents/write_up.dart';

void main() {
  final began = DateTime(2027, 1, 2, 14, 5);
  final ended = DateTime(2027, 1, 2, 14, 31, 40);

  Message message(String body, {bool isDeleted = false}) => Message(
    id: 'm1',
    channelId: 'c1',
    seq: 1,
    authorId: 'orrin',
    authorName: 'Orrin',
    body: body,
    nonce: 'n1',
    createdAt: began,
    isDeleted: isDeleted,
  );

  test('says how long something took', () {
    expect(howLong(const Duration(seconds: 50)), 'less than a minute');
    expect(howLong(const Duration(seconds: 80)), '1 minute');
    expect(howLong(const Duration(minutes: 26, seconds: 40)), '26 minutes');
    expect(howLong(const Duration(minutes: 60)), '1 hour');
    expect(howLong(const Duration(minutes: 125)), '2 hours 5 minutes');
    expect(howLong(const Duration(hours: 51)), '2 days 3 hours');
    // The clock of a device can be behind the one of the server.
    expect(howLong(const Duration(minutes: -3)), 'less than a minute');
  });

  test('says from when to when, with the day where it matters', () {
    String span(DateTime from, DateTime to) =>
        spanText(from, to, now: DateTime(2027, 1, 2, 18), has24Hours: true);
    expect(span(began, ended), 'Today, 14:05 to 14:31, 26 minutes');
    expect(
      span(DateTime(2026, 12, 31, 9), DateTime(2026, 12, 31, 9, 4)),
      '31 December 2026, 09:00 to 09:04, 4 minutes',
    );
    expect(
      span(DateTime(2027, 1, 1, 23, 50), DateTime(2027, 1, 2, 0, 10)),
      '1 January, 23:50 to 2 January, 00:10, 20 minutes',
    );
  });

  test('turns what is wrong into what was wrong', () {
    expect(wasWrong('Minecraft is down'), 'Minecraft was down');
    expect(wasWrong('The servers are slow'), 'The servers were slow');
    expect(wasWrong('This is what is wrong'), 'This was what is wrong');
    expect(wasWrong('Nobody can join'), 'Nobody can join');
    expect(wasWrong('Disk full'), 'Disk full');
  });

  group('an entry', () {
    (String, String?) said(TimelineEntry entry) => (
      entryText(entry, line: 'Minecraft is down', nameOf: (id) => 'Ben'),
      entrySource(entry),
    );
    TimelineEntry entry(
      EntryKind? kind, {
      String? by = 'Mako',
      String? person,
      Message? message,
      String words = '',
    }) => TimelineEntry(
      id: 'e1',
      kind: kind,
      at: began,
      addedByName: by,
      personName: person,
      message: message,
      words: words,
    );

    test('from the server says what happened', () {
      expect(said(entry(EntryKind.opened, person: 'Mako')), (
        'Something broke: Minecraft is down',
        'Mako opened it',
      ));
      expect(said(entry(EntryKind.opened, person: 'Orrin')), (
        'Something broke: Minecraft is down',
        'Mako opened it, and put Orrin in charge',
      ));
      expect(said(entry(EntryKind.takenOver)), ('Mako is in charge', null));
      expect(said(entry(EntryKind.ended)), ('It works again', 'Mako ended it'));
      expect(said(entry(EntryKind.openedAgain)), (
        'It is broken again',
        'Mako opened it again',
      ));
      expect(said(entry(EntryKind.takenOver, by: null)), (
        'Someone is in charge',
        null,
      ));
    });

    test('from people says what they wrote, and who', () {
      expect(
        said(entry(EntryKind.message, message: message('<@u1>, look\nat it'))),
        ('@Ben, look at it', 'From a message of Orrin'),
      );
      // Nobody can press a spoiler there, and a file has none.
      final (spoiler, _) = said(
        entry(EntryKind.message, message: message('So: ||he burns it|| wow')),
      );
      expect(spoiler, isNot(contains('burns')));
      expect(said(entry(EntryKind.words, words: 'Backups moved')), (
        'Backups moved',
        'Mako typed it',
      ));
    });

    test('keeps its place once its words are gone', () {
      final gone = entry(
        EntryKind.message,
        message: message('', isDeleted: true),
      );
      expect(said(gone), ('This message was deleted', null));
      expect(isGone(gone), isTrue);
      final empty = entry(EntryKind.words, by: null);
      expect(said(empty), ('The account that wrote this was deleted', null));
      expect(isGone(empty), isTrue);
      expect(said(entry(null)).$1, 'Something that a newer Null9 knows');
    });
  });

  group('the text of a write-up', () {
    final body = writeUpBody(
      line: 'Minecraft is down',
      beganAt: began,
      endedAt: ended,
      text: 'The disk was full.\n\nMako moved the backups.',
    );

    test('can be read in an app that knows nothing of it', () {
      final lines = body.split('\n');
      expect(lines.first, 'Minecraft was down');
      expect(lines[1], contains(', 26 minutes'));
      expect(lines[1], contains('2 January 2027'));
      expect(lines[2], '');
      expect(body, endsWith('Mako moved the backups.'));
    });

    test('is taken apart again', () {
      final parts = readWriteUp(body);
      expect(parts.title, 'Minecraft was down');
      expect(parts.text, 'The disk was full.\n\nMako moved the backups.');
      final empty = readWriteUp(
        writeUpBody(
          line: 'Disk full',
          beganAt: began,
          endedAt: ended,
          text: '',
        ),
      );
      expect((empty.title, empty.text), ('Disk full', ''));
    });

    test('hides nothing of what someone else put there', () {
      final parts = readWriteUp('Title\nsomething odd\n\nMore');
      expect(parts.title, 'Title');
      expect(parts.text, 'something odd\n\nMore');
      expect(readWriteUp('').title, '');
    });
  });

  test('the file holds everything, and nothing in it can play tricks', () {
    final file = writeUpFile(
      line: 'Minecraft is down',
      beganAt: began,
      endedAt: ended,
      inCharge: 'Mako',
      text: 'The disk was full.\nMako moved the backups.',
      entries: [
        TimelineEntry(
          id: 'e1',
          kind: EntryKind.opened,
          at: began,
          addedByName: 'Mako',
          personName: 'Mako',
        ),
        TimelineEntry(
          id: 'e2',
          kind: EntryKind.words,
          at: DateTime(2027, 1, 1, 23, 50),
          addedByName: 'Mako',
          words: 'A \u202Etrick\u0007',
        ),
      ],
      tasks: const [
        (title: 'Delete backups after 14 days', person: 'Mako'),
        (title: 'Warn us before the disk is full', person: null),
      ],
      nameOf: (id) => null,
      has24Hours: true,
    );
    expect(file, '''
Minecraft was down

2 January 2027, 14:05 to 14:31, 26 minutes
Mako was in charge

What happened

The disk was full.
Mako moved the backups.

The timeline

14:05  Something broke: Minecraft is down (Mako opened it)
1 January, 23:50  A trick (Mako typed it)

What is left to do

- Delete backups after 14 days (Mako)
- Warn us before the disk is full (nobody has it)
''');
    expect(
      writeUpFileName('Minecraft is down', began),
      'Minecraft was down, 2027-01-02.txt',
    );
  });
}
