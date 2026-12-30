import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/markup.dart';
import 'package:null9/times/moment.dart';

/// What `in_zone.dart` answers to each of [asked] in [zone].
Future<List<String>> _inZone(
  String zone,
  List<Map<String, Object?>> asked,
) async {
  final root = Platform.environment['FLUTTER_ROOT']!;
  final process = await Process.start(
    '$root/bin/cache/dart-sdk/bin/dart',
    ['test/times/in_zone.dart'],
    environment: {'TZ': zone},
  );
  process.stdin.writeln(jsonEncode(asked));
  await process.stdin.close();
  final [output, errors] = await Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  expect(await process.exitCode, 0, reason: errors);
  return (jsonDecode(output) as List).cast();
}

void main() {
  final moment = DateTime.utc(2027, 1, 2, 17);
  const sent = '\u20682 January 2027, 17:00 UTC\u2069';

  test('is sent as its words, with marks that nobody sees', () {
    expect(writeMoment(moment), sent);
    expect(momentsIn('from $sent on'), [moment]);
    for (final other in [
      DateTime.utc(2024, 2, 29, 0, 5),
      DateTime.utc(987, 12, 31, 23, 59),
    ]) {
      expect(momentsIn(writeMoment(other)), [other]);
    }
  });

  test('an app that knows no times shows the words with their zone', () {
    // What parseMessage did before there were times, and still does without the switch.
    final [ParagraphBlock(:runs)] = parseMessage('Free on $sent, all evening')
        .cast<ParagraphBlock>();
    expect(
      runs.map((run) => run.text).join(),
      'Free on 2 January 2027, 17:00 UTC, all evening',
    );
    expect(runs.every((run) => run.moment == null), isTrue);
  });

  test('only takes what was sent as a time', () {
    for (final text in [
      '2 January 2027, 17:00 UTC',
      '\u206831 February 2027, 17:00 UTC\u2069',
      '\u20682 January 2027, 25:00 UTC\u2069',
      '\u206802 January 2027, 17:00 UTC\u2069',
      '\u20682 January 2027, 17:00\u2069',
      '\u20680 January 2027, 17:00 UTC\u2069',
    ]) {
      expect(momentsIn(text), isEmpty, reason: text);
      final [ParagraphBlock(:runs)] = parseMessage(
        text,
        hasMoments: true,
      ).cast<ParagraphBlock>();
      expect(runs.map((run) => run.text).join(), withoutHiddenControls(text));
      expect(runs.every((run) => run.moment == null), isTrue);
    }
  });

  test('a time stands in formatted text, but not in code or a link', () {
    List<TextRun> read(String text) =>
        (parseMessage(text, hasMoments: true).single as ParagraphBlock).runs;
    expect(read('a **$sent**').last.moment, moment);
    expect(read('a **$sent**').last.bold, isTrue);
    final code = read('`$sent`').single;
    expect((code.code, code.moment), (true, null));
    expect(code.text, '2 January 2027, 17:00 UTC');
    final block =
        parseMessage('```\n$sent\n```', hasMoments: true).single as CodeBlock;
    expect(block.code, '2 January 2027, 17:00 UTC');
    final link = read('[$sent](https://a.example)').single;
    expect((link.text, link.moment), ('2 January 2027, 17:00 UTC', null));
    expect(isOnlyEmoji(parseMessage(sent, hasMoments: true)), isFalse);
  });

  test('says how far it is', () {
    final now = DateTime(2026, 6, 10, 12);
    String at(DateTime moment) => distanceTo(moment, now: now);
    String after(Duration time) => at(now.add(time));
    String before(Duration time) => at(now.subtract(time));
    expect(after(Duration.zero), 'now');
    expect(after(const Duration(seconds: 1)), 'in 1 minute');
    expect(before(const Duration(seconds: 59)), 'now');
    expect(after(const Duration(minutes: 12)), 'in 12 minutes');
    expect(after(const Duration(minutes: 11, seconds: 5)), 'in 12 minutes');
    expect(before(const Duration(minutes: 1)), '1 minute ago');
    expect(after(const Duration(minutes: 59, seconds: 1)), 'in 1 hour');
    expect(after(const Duration(hours: 3, minutes: 2)), 'in 3 hours');
    expect(before(const Duration(hours: 3)), '3 hours ago');
    expect(at(DateTime(2026, 6, 11, 18)), 'in 1 day');
    expect(at(DateTime(2026, 6, 13, 9)), 'in 3 days');
    expect(at(DateTime(2026, 5, 20)), '3 weeks ago');
    expect(at(DateTime(2026, 11, 10)), 'in 5 months');
    expect(at(DateTime(2025, 3, 3)), 'last year');
    expect(at(DateTime(2027, 12, 3)), 'next year');
    expect(at(DateTime(2020)), '6 years ago');
    // Whole years, and not how many times the year changes.
    for (final (year, words) in [(2028, 'in 1 year'), (2029, 'in 2 years')]) {
      final far = DateTime(year, 1, 5);
      expect(distanceTo(far, now: DateTime(2026, 12, 29)), words);
    }
    expect(
      distanceTo(DateTime(2028, 12, 31), now: DateTime(2028)),
      'next year',
    );
  });

  test('says the day as people would', () {
    final now = DateTime(2026, 12, 30, 15);
    String at(DateTime moment, {bool has24Hours = true}) =>
        shortMoment(moment, now: now, has24Hours: has24Hours);
    expect(at(DateTime(2026, 12, 30, 18)), 'today, 18:00');
    expect(at(DateTime(2026, 12, 31, 9, 5)), 'tomorrow, 09:05');
    expect(at(DateTime(2026, 12, 29)), 'yesterday, 00:00');
    expect(at(DateTime(2027, 1, 2, 18)), 'Sat, 2 January, 18:00');
    expect(at(DateTime(2026, 12, 24, 18)), 'Thu, 24 December, 18:00');
    expect(at(DateTime(2026, 12, 23, 18)), '23 December, 18:00');
    expect(at(DateTime(2027, 1, 6, 18)), '6 January 2027, 18:00');
    expect(at(DateTime(2025, 3, 3, 20)), '3 March 2025, 20:00');
    expect(at(DateTime(2026, 12, 30, 18), has24Hours: false), 'today, 6:00 PM');
    expect(at(DateTime(2026, 12, 30), has24Hours: false), 'today, 12:00 AM');
    expect(
      longMoment(DateTime(2027, 1, 2, 18), has24Hours: true),
      'Saturday, 2 January 2027, 18:00',
    );
  });

  test('stands in plain text as the time here', () {
    final here = DateTime(2027, 1, 2, 18);
    expect(
      withLocalMoments(
        'Free on ${writeMoment(here)}.',
        now: DateTime(2026, 12, 30),
        has24Hours: true,
      ),
      'Free on Sat, 2 January, 18:00.',
    );
    expect(
      withoutMomentMarks('Free on $sent.'),
      'Free on 2 January 2027, 17:00 UTC.',
    );
  });

  test('reads a time of day as people type it', () {
    for (final (typed, hour, minute) in [
      ('18:00', 18, 0),
      (' 7.30 ', 7, 30),
      ('6 pm', 18, 0),
      ('6:30PM', 18, 30),
      ('12 am', 0, 0),
      ('12 p.m.', 12, 0),
    ]) {
      expect(readClock(typed), (hour: hour, minute: minute), reason: typed);
    }
    for (final typed in ['', '8', '24:00', '13 pm', '0 am', '7:60', 'noon']) {
      expect(readClock(typed), isNull, reason: typed);
    }
  });

  test('takes the next time that the clocks show it', () {
    final now = DateTime(2026, 6, 10, 12);
    expect(nextAt('18:00', now), DateTime(2026, 6, 10, 18).toUtc());
    expect(nextAt('9:00', now), DateTime(2026, 6, 11, 9).toUtc());
    expect(nextAt('soon', now), isNull);
  });

  test('knows where the week begins', () {
    expect(firstWeekday('US'), DateTime.sunday);
    expect(firstWeekday('DE'), DateTime.monday);
    expect(firstWeekday('EG'), DateTime.saturday);
    expect(firstWeekday(null), DateTime.monday);
    expect(firstWeekday('S'), DateTime.monday);
  });

  group('in other time zones', () {
    const evening = {
      'moment': '2027-01-02T17:00:00Z',
      'now': '2026-12-30T12:00:00Z',
    };

    test('shows the same moment to each reader', () async {
      final shown = await Future.wait([
        for (final zone in [
          'Europe/Berlin',
          'Asia/Kolkata',
          'Asia/Kathmandu',
          'Pacific/Auckland',
          'America/St_Johns',
        ])
          _inZone(zone, [evening]),
      ]);
      expect(shown.expand((one) => one), [
        'Sat, 2 January, 18:00',
        'Sat, 2 January, 22:30',
        'Sat, 2 January, 22:45',
        // It is another day there already.
        'Sun, 3 January, 06:00',
        'Sat, 2 January, 13:30',
      ]);
    });

    test('keeps to summer time', () async {
      final [berlin, howe, kolkata] = await Future.wait([
        _inZone('Europe/Berlin', const [
          {'moment': '2027-03-28T00:59:00Z', 'now': '2027-03-27T12:00:00Z'},
          {'moment': '2027-03-28T01:00:00Z', 'now': '2027-03-27T12:00:00Z'},
          {
            'clock': [2027, 3, 27, 18, 0],
          },
          {
            'clock': [2027, 3, 28, 2, 30],
          },
          {
            'clock': [2027, 3, 28, 18, 0],
          },
          {
            'clock': [2027, 10, 31, 2, 30],
          },
          {
            'clock': [2027, 10, 31, 1, 59],
          },
          {
            'clock': [2027, 10, 31, 3, 0],
          },
          {
            'clock': [2027, 11, 1, 2, 30],
          },
        ]),
        // Its clocks move by half an hour.
        _inZone('Australia/Lord_Howe', const [
          {
            'clock': [2027, 10, 3, 2, 15],
          },
          {
            'clock': [2027, 4, 4, 1, 45],
          },
          {
            'clock': [2027, 4, 4, 2, 0],
          },
        ]),
        _inZone('Asia/Kolkata', const [
          {
            'clock': [2027, 6, 1, 0, 15],
          },
        ]),
      ]);
      expect(berlin, [
        'tomorrow, 01:59',
        'tomorrow, 03:00',
        '27 March 2027, 17:00 UTC, none, 18:00',
        '28 March 2027, 01:30 UTC, skipped, 03:30',
        '28 March 2027, 16:00 UTC, none, 18:00',
        '31 October 2027, 00:30 UTC, repeated, 02:30',
        '30 October 2027, 23:59 UTC, none, 01:59',
        '31 October 2027, 02:00 UTC, none, 03:00',
        '1 November 2027, 01:30 UTC, none, 02:30',
      ]);
      expect(howe, [
        '2 October 2027, 15:45 UTC, skipped, 02:45',
        '3 April 2027, 14:45 UTC, repeated, 01:45',
        '3 April 2027, 15:30 UTC, none, 02:00',
      ]);
      expect(kolkata, ['31 May 2027, 18:45 UTC, none, 00:15']);
    });
  }, skip: Platform.isLinux ? null : 'TZ sets the time zone only on Linux.');
}
