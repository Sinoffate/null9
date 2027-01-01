import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/free_times/free_times.dart';

/// What `in_zone.dart` answers to [asked] in [zone].
Future<Map<String, dynamic>> _inZone(
  String zone,
  Map<String, Object> asked,
) async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final process = await Process.start(
    flutter == null ? 'dart' : '$flutter/bin/cache/dart-sdk/bin/dart',
    ['test/free_times/in_zone.dart'],
    environment: {'TZ': zone},
  );
  process.stdin.writeln(jsonEncode(asked));
  await process.stdin.close();
  final problems = process.stderr.transform(utf8.decoder).join();
  final said = await process.stdout.transform(utf8.decoder).join();
  expect(await process.exitCode, 0, reason: await problems);
  return jsonDecode(said) as Map<String, dynamic>;
}

void main() {
  final friday = AskedDay(DateTime.utc(2027, 1, 8, 18), 6);
  final saturday = AskedDay(DateTime.utc(2027, 1, 9, 18), 6);
  final days = [friday, saturday];
  FreeAnswer says(String id, String first, [String second = '000000']) =>
      FreeAnswer(id: id, name: id, marks: readMarks([first, second], days));
  final before = DateTime.utc(2027);

  group('marks', () {
    test('are read and written, and what does not fit is not free', () {
      final marks = readMarks(['210', '2220009999'], days);
      expect(writeMarks(marks), ['210000', '222000']);
      expect(writeMarks(noMarks(days)), ['000000', '000000']);
    });

    test('change only where they are asked to', () {
      final none = noMarks(days);
      final some = marked(none, [(day: 1, at: 2)], FreeMark.free);
      expect(writeMarks(some), ['000000', '002000']);
      expect(writeMarks(none), ['000000', '000000']);
      expect(areSame(none, some), isFalse);
      expect(areSame(none, noMarks(days)), isTrue);
    });

    test('of two devices come together', () {
      Marks read(String text) => readMarks([text], [friday]);
      expect(
        writeMarks(
          withChanges(
            read('222000'),
            before: read('000011'),
            now: read('000220'),
          ),
        ),
        // The last one was marked here, and is not any more.
        ['222220'],
      );
    });
  });

  group('the best times', () {
    String text(Stretch time) => '${time.day} ${time.from}-${time.to}';
    List<String> best(List<FreeAnswer> answers, {DateTime? now}) =>
        bestTimes(days, answers, now: now ?? before).map(text).toList();

    test('are those when most are free, for as long as all of them can', () {
      expect(
        best([
          says('ann', '022220', '220000'),
          says('vee', '222200', '220000'),
          says('tess', '002222', '000000'),
        ]),
        ['0 2-4', '1 0-2'],
      );
    });

    test('count who can if need be next, then how long they are', () {
      expect(
        best([
          says('ann', '200222', '020022'),
          says('vee', '000000', '010000'),
        ]),
        ['1 1-2', '0 3-6', '1 4-6'],
      );
    });

    test('are to come', () {
      final now = DateTime.utc(2027, 1, 8, 19);
      expect(best([says('ann', '222200')], now: now), ['0 2-4']);
      expect(best([says('ann', '220000')], now: now), isEmpty);
    });

    test('are none while nobody is free', () {
      expect(best([says('ann', '111000')]), isEmpty);
      expect(best([]), isEmpty);
    });
  });

  test('who can says for which part, and never who can not', () {
    final who = WhoCan([
      says('ann', '222222'),
      says('vee', '111111'),
      says('tess', '221000'),
      says('mako', '000022'),
      says('dax', '202000'),
      says('priya', '000000'),
    ], const Stretch(0, 0, 6));
    expect([for (final one in who.free) one.id], ['ann']);
    expect(who.ifNeedBe, 1);
    expect(
      [
        for (final one in who.partly)
          (one.who.id, one.isWhole, one.isIfNeedBe, one.when),
      ],
      [
        ('vee', true, true, const Stretch(0, 0, 6)),
        ('tess', false, true, const Stretch(0, 0, 3)),
        ('mako', false, false, const Stretch(0, 4, 6)),
        ('dax', false, false, null),
      ],
    );
  });

  test('each half hour has its numbers', () {
    final counts = countsOf(days, [
      says('ann', '210000'),
      says('vee', '220000'),
    ]);
    expect(counts[0][0], (free: 2, ifNeedBe: 0));
    expect(counts[0][1], (free: 1, ifNeedBe: 1));
    expect(counts[1][0], (free: 0, ifNeedBe: 0));
  });

  group('an event', () {
    // The second day follows the first without a gap.
    final two = [friday, AskedDay(friday.endsAt, 2)];
    final times = FreeTimes(
      title: '',
      days: two,
      endsAt: two.last.endsAt,
      answers: [
        for (final (id, marks) in [
          ('ann', ['000222', '20']),
          ('vee', ['000212', '22']),
          ('tess', ['222220', '22']),
        ])
          FreeAnswer(id: id, name: id, marks: readMarks(marks, two)),
      ],
    );
    (String, String) at(DateTime start, [DateTime? end]) {
      final (:coming, :asked) = whoComes(times, start, end);
      String ids(List<FreeAnswer> all) => all.map((one) => one.id).join(' ');
      return (ids(coming), ids(asked));
    }

    test('has whoever is free for all of it, also over two days', () {
      expect(
        at(DateTime.utc(2027, 1, 8, 20), DateTime.utc(2027, 1, 8, 21, 30)),
        ('ann', 'vee'),
      );
    });

    test('without an end counts the half hour in which it starts', () {
      expect(at(DateTime.utc(2027, 1, 8, 19, 45)), ('ann vee tess', ''));
      expect(at(DateTime.utc(2027, 1, 8, 20)), ('ann tess', 'vee'));
    });

    test('at a time that nobody was asked about has nobody', () {
      expect(at(DateTime.utc(2027, 1, 8, 17)), ('', ''));
      expect(at(DateTime.utc(2027, 1, 8, 21), DateTime.utc(2027, 1, 8, 23)), (
        '',
        '',
      ));
    });
  });

  group('in other time zones', () {
    // The clocks in Berlin go back in the night to the 31st, a week before New York.
    const asked = {
      'dates': ['2027-10-30', '2027-11-01'],
      'from': 20 * 60,
      'to': 24 * 60,
    };

    test(
      'people see the same moments, also over a change of the clocks',
      () async {
        final berlin = await _inZone('Europe/Berlin', asked);
        expect(berlin['days'], [
          {'starts_at': '2027-10-30T18:00:00.000Z', 'half_hours': 8},
          {'starts_at': '2027-11-01T19:00:00.000Z', 'half_hours': 8},
        ]);
        expect(berlin['hours'], [20 * 60, 24 * 60]);

        final others = {'days': berlin['days'] as Object};
        final newYork = await _inZone('America/New_York', others);
        // The 14 stands for 14:00 on the first day, and 15:00 is on both.
        expect((newYork['rows'] as List).take(3), [
          '14:00 0 -',
          '14:30 1 -',
          '15:00 2 0',
        ]);
        expect(newYork['hours'], isNull);

        final helsinki = await _inZone('Europe/Helsinki', others);
        expect((helsinki['rows'] as List).skip(5), [
          '23:30 5 5',
          '+1 0:00 6 6',
          '+1 0:30 7 7',
        ]);

        final kathmandu = await _inZone('Asia/Kathmandu', others);
        expect(kathmandu['rows'], contains('23:45 0 -'));
      },
    );

    test('an hour that comes twice stands twice', () async {
      final berlin = await _inZone('Europe/Berlin', {
        'dates': ['2027-10-30', '2027-10-31'],
        'from': 60,
        'to': 4 * 60,
      });
      expect(berlin['days'], [
        {'starts_at': '2027-10-29T23:00:00.000Z', 'half_hours': 6},
        {'starts_at': '2027-10-30T23:00:00.000Z', 'half_hours': 8},
      ]);
      expect(berlin['rows'], [
        '1:00 0 0',
        '1:30 1 1',
        '2:00 2 2',
        '2:30 3 3',
        '2:00 again - 4',
        '2:30 again - 5',
        '3:00 4 6',
        '3:30 5 7',
      ]);
      expect(berlin['notes'], ['back on 31, 2:00']);
    });

    test('an hour that the clocks skip is not there', () async {
      final berlin = await _inZone('Europe/Berlin', {
        'dates': ['2027-03-27', '2027-03-28'],
        'from': 60,
        'to': 4 * 60,
      });
      expect(berlin['rows'], [
        '1:00 0 0',
        '1:30 1 1',
        '2:00 2 -',
        '2:30 3 -',
        '3:00 4 2',
        '3:30 5 3',
      ]);
      expect(berlin['notes'], ['forward on 28, 2:00']);
      final skipped = await _inZone('Europe/Berlin', {
        'dates': ['2027-03-28'],
        'from': 2 * 60,
        'to': 3 * 60,
      });
      expect(skipped['days'], isEmpty);
    });

    test('a whole day has as many hours as the clocks give it', () async {
      final berlin = await _inZone('Europe/Berlin', {
        'dates': ['2027-10-31', '2027-11-01'],
        'from': 0,
        'to': 0,
      });
      expect(berlin['days'], [
        {'starts_at': '2027-10-30T22:00:00.000Z', 'half_hours': 50},
        {'starts_at': '2027-10-31T23:00:00.000Z', 'half_hours': 48},
      ]);
    });
  }, skip: Platform.isLinux ? null : 'TZ sets the time zone only on Linux.');
}
