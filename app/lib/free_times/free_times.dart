/// When people are free. Nothing here needs Flutter, so that a test can run it in other time
/// zones.
library;

import '../times/moment.dart';

const halfHour = Duration(minutes: 30);

/// What someone says about one half hour.
enum FreeMark {
  not('0'),
  ifNeedBe('1'),
  free('2');

  const FreeMark(this.digit);

  /// What the server calls it.
  final String digit;
}

/// The marks of one person: a list for each day, with one for each half hour.
typedef Marks = List<List<FreeMark>>;

/// A half hour, by its places in the list of days and in the day.
typedef Slot = ({int day, int at});

/// The hours of one day that people can choose from.
class AskedDay {
  AskedDay(DateTime startsAt, this.halfHours) : startsAt = startsAt.toUtc();

  AskedDay.fromJson(Map<String, dynamic> json)
    : startsAt = DateTime.parse(json['starts_at'] as String).toUtc(),
      halfHours = json['half_hours'] as int;

  final DateTime startsAt;
  final int halfHours;

  /// When a half hour starts. At [halfHours], this is the end of the day.
  DateTime at(int place) => startsAt.add(halfHour * place);
  DateTime get endsAt => at(halfHours);

  Map<String, dynamic> toJson() => {
    'starts_at': startsAt.toIso8601String(),
    'half_hours': halfHours,
  };
}

/// Someone who said when they are free.
class FreeAnswer {
  const FreeAnswer({required this.id, required this.name, required this.marks});

  final String id;
  final String name;
  final Marks marks;
}

/// The question in a message. With [answers], also what everyone said.
class FreeTimes {
  const FreeTimes({
    required this.title,
    required this.days,
    required this.endsAt,
    this.answered = 0,
    this.people = const [],
    this.isMine = false,
    this.event,
    this.areAnswersDeleted = false,
    this.answers = const [],
    this.version,
  });

  factory FreeTimes.fromJson(Map<String, dynamic> json) {
    final days = [
      for (final day in json['days'] as List)
        AskedDay.fromJson(day as Map<String, dynamic>),
    ];
    return FreeTimes(
      title: json['title'] as String,
      days: days,
      endsAt: DateTime.parse(json['ends_at'] as String).toUtc(),
      answered: json['answered'] as int,
      people: [
        for (final person in json['people'] as List)
          (id: person['user_id'] as String, name: person['name'] as String),
      ],
      isMine: json['mine'] as bool,
      event: switch (json['event']) {
        final Map<String, dynamic> event => (
          id: event['id'] as String,
          startsAt: DateTime.parse(event['starts_at'] as String).toUtc(),
        ),
        _ => null,
      },
      areAnswersDeleted: json['answers_deleted'] as bool,
      answers: [
        for (final answer in json['answers'] as List? ?? const [])
          FreeAnswer(
            id: answer['user_id'] as String,
            name: answer['name'] as String,
            marks: readMarks((answer['days'] as List).cast<String>(), days),
          ),
      ],
      version: json['version'] as String?,
    );
  }

  /// What it is for, as typed by whoever asked, so never trusted.
  final String title;

  /// The first one first.
  final List<AskedDay> days;
  final DateTime endsAt;

  /// How many people answered.
  final int answered;

  /// The first few of them.
  final List<({String id, String name})> people;

  /// Whether this person answered.
  final bool isMine;

  /// The event that someone planned from it.
  final ({String id, DateTime startsAt})? event;
  final bool areAnswersDeleted;

  /// Empty in a message, which does not hold them.
  final List<FreeAnswer> answers;

  /// Which answer of this person's it is, for the next change. Null without one.
  final String? version;

  bool isOver(DateTime now) => !now.isBefore(endsAt);
}

/// Reads what the server says about [days]. What does not fit counts as not free.
Marks readMarks(List<String> texts, List<AskedDay> days) => [
  for (final (place, day) in days.indexed)
    [
      for (var at = 0; at < day.halfHours; at++)
        switch (texts.elementAtOrNull(place)) {
          final text? when at < text.length => switch (text[at]) {
            '2' => FreeMark.free,
            '1' => FreeMark.ifNeedBe,
            _ => FreeMark.not,
          },
          _ => FreeMark.not,
        },
    ],
];

List<String> writeMarks(Marks marks) => [
  for (final day in marks) day.map((mark) => mark.digit).join(),
];

Marks noMarks(List<AskedDay> days) => readMarks(const [], days);

/// [marks] with [mark] at each of [slots].
Marks marked(Marks marks, Iterable<Slot> slots, FreeMark mark) {
  final changed = [
    for (final day in marks) [...day],
  ];
  for (final (:day, :at) in slots) {
    changed[day][at] = mark;
  }
  return changed;
}

bool areSame(Marks one, Marks other) =>
    writeMarks(one).join(' ') == writeMarks(other).join(' ');

/// [theirs], with what changed from [before] to [now].
Marks withChanges(Marks theirs, {required Marks before, required Marks now}) =>
    [
      for (final (day, marks) in theirs.indexed)
        [
          for (final (at, mark) in marks.indexed)
            now[day][at] == before[day][at] ? mark : now[day][at],
        ],
    ];

/// The days that someone asks about, for these hours of this device's clocks. [days] have no
/// zone: each is midnight in UTC. [from] and [to] count minutes, and an end that is not after
/// the start is on the next day. Leaves out a day on which the clocks skip all of it.
List<AskedDay> daysAt(Iterable<DateTime> days, int from, int to) {
  DateTime on(DateTime day, int minutes) => atClock(
    DateTime.utc(day.year, day.month, day.day + minutes ~/ (24 * 60)),
    minutes ~/ 60 % 24,
    minutes % 60,
  ).moment;
  final end = to > from ? to : to + 24 * 60;
  return [
    for (final day in [...days]..sort())
      if ((on(day, from), on(day, end)) case (final first, final last)
          when last.difference(first) >= halfHour)
        AskedDay(first, last.difference(first).inMinutes ~/ 30),
  ];
}

/// One row of a table with all days beside each other.
class TableRow {
  const TableRow(this.minutes, this.places, {this.isSecond = false});

  /// Since midnight at the start of each day, as the clocks show it. More than a day's worth
  /// is on the next day.
  final int minutes;

  /// The half hour of each day that is here. Null where that day has none.
  final List<int?> places;

  /// Whether the clocks went back, and show this time once more.
  final bool isSecond;

  int get daysLater => minutes ~/ (24 * 60);
  int get hour => minutes ~/ 60 % 24;
  int get minute => minutes % 60;
}

/// What the clocks do within the hours of a day.
typedef ClockNote = ({DateTime day, bool goBack, int hour, int minute});

/// The days beside each other, by the clocks of this device.
class DayTable {
  DayTable(this.days) {
    final found = <(int, bool), List<int?>>{};
    for (final (place, day) in days.indexed) {
      final first = day.startsAt.toLocal();
      final seen = <int>{};
      int? before;
      for (var at = 0; at < day.halfHours; at++) {
        final local = day.at(at).toLocal();
        final minutes =
            daysBetween(first, local) * 24 * 60 +
            local.hour * 60 +
            local.minute;
        final isSecond = !seen.add(minutes);
        (found[(minutes, isSecond)] ??= List.filled(days.length, null))[place] =
            at;
        if (before != null && minutes != before + 30) {
          final other = minutes > before ? before + 30 : minutes;
          clockNotes.add((
            day: local,
            goBack: minutes <= before,
            hour: other ~/ 60 % 24,
            minute: other % 60,
          ));
        }
        before = minutes;
      }
    }
    // The hour that comes twice stands twice in a row, not each half hour of it.
    final keys = found.keys.toList()..sort(_compare);
    rows = [
      for (final key in keys) TableRow(key.$1, found[key]!, isSecond: key.$2),
    ];
  }

  /// By where a day has them after each other, and else by the clock. Only times that come
  /// twice are out of the order of the clock.
  static int _compare((int, bool) a, (int, bool) b) {
    // The clocks go back by an hour nearly everywhere, and at a full hour.
    int key((int, bool) one) =>
        one.$1 ~/ 60 * 4 + (one.$2 ? 2 : 0) + one.$1 % 60 ~/ 30;
    final byKey = key(a).compareTo(key(b));
    return byKey != 0 ? byKey : a.$1.compareTo(b.$1);
  }

  final List<AskedDay> days;
  late final List<TableRow> rows;
  final List<ClockNote> clockNotes = [];

  /// The row of each half hour.
  int rowOf(Slot slot) =>
      rows.indexWhere((row) => row.places[slot.day] == slot.at);

  /// The hours, if they are the same on every day: minutes since midnight of the first half
  /// hour and of the end.
  ({int from, int to})? get sameHours {
    ({int from, int to})? found;
    for (final day in days) {
      final first = day.startsAt.toLocal(), last = day.endsAt.toLocal();
      final hours = (
        from: first.hour * 60 + first.minute,
        to: daysBetween(first, last) * 24 * 60 + last.hour * 60 + last.minute,
      );
      if (found != null && found != hours) return null;
      found = hours;
    }
    return found;
  }
}

/// Half hours after each other on one day.
class Stretch {
  const Stretch(this.day, this.from, this.to);

  final int day;

  /// The first one, and the one after the last.
  final int from, to;

  int get length => to - from;

  Iterable<Slot> get slots => [
    for (var at = from; at < to; at++) (day: day, at: at),
  ];

  bool has(Slot slot) => slot.day == day && slot.at >= from && slot.at < to;

  bool meets(Stretch other) =>
      other.day == day && other.from < to && from < other.to;

  @override
  bool operator ==(Object other) =>
      other is Stretch &&
      other.day == day &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(day, from, to);
}

/// Someone who can for a part of a time, or only if need be.
typedef Partly = ({
  FreeAnswer who,

  /// Whether they can for all of it.
  bool isWhole,
  bool isIfNeedBe,

  /// The half hours for which they can, if those follow each other.
  Stretch? when,
});

/// Who can at a time. It never says who can't.
class WhoCan {
  WhoCan(List<FreeAnswer> answers, Stretch time) {
    for (final answer in answers) {
      final marks = answer.marks[time.day].sublist(time.from, time.to);
      if (marks.every((mark) => mark == FreeMark.free)) {
        free.add(answer);
        continue;
      }
      final first = marks.indexWhere((mark) => mark != FreeMark.not);
      if (first < 0) continue;
      final last = marks.lastIndexWhere((mark) => mark != FreeMark.not);
      final part = marks.sublist(first, last + 1);
      final isWhole = part.length == marks.length;
      final isOne = !part.contains(FreeMark.not);
      partly.add((
        who: answer,
        isWhole: isWhole && isOne,
        isIfNeedBe: part.contains(FreeMark.ifNeedBe),
        when: isOne
            ? Stretch(time.day, time.from + first, time.from + last + 1)
            : null,
      ));
    }
  }

  /// Those who are free for all of it.
  final List<FreeAnswer> free = [];
  final List<Partly> partly = [];

  /// Those who can for all of it, but only if need be.
  int get ifNeedBe => partly.where((one) => one.isWhole).length;
}

/// How many are free in each half hour, and how many more can if need be.
List<List<({int free, int ifNeedBe})>> countsOf(
  List<AskedDay> days,
  List<FreeAnswer> answers,
) => [
  for (final (place, day) in days.indexed)
    [
      for (var at = 0; at < day.halfHours; at++)
        (
          free: answers
              .where((one) => one.marks[place][at] == FreeMark.free)
              .length,
          ifNeedBe: answers
              .where((one) => one.marks[place][at] == FreeMark.ifNeedBe)
              .length,
        ),
    ],
];

/// Up to [most] times to come that suit most people: by how many are free, then by how many
/// can if need be, then by how long. No two of them are at the same time.
List<Stretch> bestTimes(
  List<AskedDay> days,
  List<FreeAnswer> answers, {
  required DateTime now,
  int most = 3,
}) {
  final found = <Stretch, (int, int)>{};
  for (final (place, day) in days.indexed) {
    final isPast = [
      for (var at = 0; at < day.halfHours; at++) day.at(at).isBefore(now),
    ];
    for (var at = 0; at < day.halfHours; at++) {
      if (isPast[at]) continue;
      final group = [
        for (final answer in answers)
          if (answer.marks[place][at] == FreeMark.free) answer,
      ];
      if (group.isEmpty) continue;
      bool suits(int other) =>
          other >= 0 &&
          other < day.halfHours &&
          !isPast[other] &&
          group.every((one) => one.marks[place][other] == FreeMark.free);
      // As long as all of them can.
      var from = at, to = at + 1;
      while (suits(from - 1)) {
        from--;
      }
      while (suits(to)) {
        to++;
      }
      final time = Stretch(place, from, to);
      found[time] ??= (group.length, WhoCan(answers, time).ifNeedBe);
    }
  }
  final sorted = found.keys.toList()
    ..sort((a, b) {
      final (aFree, aMaybe) = found[a]!;
      final (bFree, bMaybe) = found[b]!;
      return [
        bFree.compareTo(aFree),
        bMaybe.compareTo(aMaybe),
        b.length.compareTo(a.length),
        a.day.compareTo(b.day),
        a.from.compareTo(b.from),
      ].firstWhere((order) => order != 0, orElse: () => 0);
    });
  final best = <Stretch>[];
  for (final time in sorted) {
    if (best.length == most) break;
    if (!best.any(time.meets)) best.add(time);
  }
  return best;
}

/// The half hours that an event at this time takes. Null if not all of it was asked about.
List<Slot>? slotsAt(List<AskedDay> days, DateTime start, DateTime? end) {
  final slots = <Slot>[];
  // Everything before this is in [slots]. Two days can follow each other without a gap.
  var until = start;
  for (final (place, day) in days.indexed) {
    for (var at = 0; at < day.halfHours; at++) {
      if (until.isBefore(day.at(at)) || !until.isBefore(day.at(at + 1))) {
        continue;
      }
      slots.add((day: place, at: at));
      until = day.at(at + 1);
      // Without an end, the half hour in which it starts counts.
      if (end == null || !until.isBefore(end)) return slots;
    }
  }
  return null;
}

/// Who comes to an event at this time, because they are free for all of it, and who only can
/// if need be. The server decides in the same way.
({List<FreeAnswer> coming, List<FreeAnswer> asked}) whoComes(
  FreeTimes times,
  DateTime start,
  DateTime? end,
) {
  final slots = slotsAt(times.days, start, end);
  final coming = <FreeAnswer>[], asked = <FreeAnswer>[];
  for (final answer in slots == null ? const <FreeAnswer>[] : times.answers) {
    final marks = [for (final (:day, :at) in slots!) answer.marks[day][at]];
    if (marks.contains(FreeMark.not)) continue;
    (marks.contains(FreeMark.ifNeedBe) ? asked : coming).add(answer);
  }
  return (coming: coming, asked: asked);
}
