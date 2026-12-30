/// Times in messages. Nothing here needs Flutter, so that a test can run it in other time
/// zones.
library;

/// These stand around a time in a message. They only keep its letters in order next to
/// Arabic or Hebrew, so an app that knows nothing of times shows the text between them.
const _open = '\u2068';
const _close = '\u2069';

const monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const _dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// A time in a message, with its marks. Someone who types the same words has no marks, so
/// their text stays text.
final momentPattern = RegExp(
  '$_open(\\d{1,2} (?:${monthNames.join('|')}) \\d{4}, \\d{2}:\\d{2} UTC)$_close',
);

final _parts = RegExp(r'^(\d{1,2}) (\w+) (\d{4}), (\d{2}):(\d{2}) UTC$');

/// How [moment] is sent, to the minute. The words are all there is, so what one app reads
/// can't differ from what another shows.
String writeMoment(DateTime moment) => '$_open${momentWords(moment)}$_close';

/// The same without the marks, such as "2 January 2027, 17:00 UTC".
String momentWords(DateTime moment) {
  final utc = moment.toUtc();
  return '${_day(utc)} ${'${utc.year}'.padLeft(4, '0')}, '
      '${_two(utc.hour)}:${_two(utc.minute)} UTC';
}

/// Reads [momentWords]. Null for a day or a time that there is not, such as 31 February.
DateTime? readMoment(String words) {
  final match = _parts.firstMatch(words);
  if (match == null) return null;
  final month = monthNames.indexOf(match[2]!) + 1;
  final [day, year, hour, minute] = [
    for (final group in const [1, 3, 4, 5]) int.parse(match[group]!),
  ];
  final moment = DateTime.utc(year, month, day, hour, minute);
  return momentWords(moment) == words ? moment : null;
}

/// The times in [text], in order.
List<DateTime> momentsIn(String text) => [
  for (final match in momentPattern.allMatches(text)) ?readMoment(match[1]!),
];

/// [text] with its times as they are on this device, as plain words.
String withLocalMoments(
  String text, {
  required DateTime now,
  required bool has24Hours,
}) => text.replaceAllMapped(momentPattern, (match) {
  final moment = readMoment(match[1]!);
  return moment == null
      ? match[1]!
      : shortMoment(moment, now: now, has24Hours: has24Hours);
});

/// [text] without the marks of its times.
String withoutMomentMarks(String text) =>
    text.replaceAllMapped(momentPattern, (match) => match[1]!);

/// Such as "Sat, 2 January, 18:00", in the time zone of this device.
String shortMoment(
  DateTime moment, {
  required DateTime now,
  required bool has24Hours,
}) {
  final at = moment.toLocal();
  final clock = clockWords(at.hour, at.minute, has24Hours: has24Hours);
  final days = daysBetween(now.toLocal(), at);
  final day = switch (days) {
    -1 => 'yesterday',
    0 => 'today',
    1 => 'tomorrow',
    >= -6 && <= 6 => '${weekdayName(at).substring(0, 3)}, ${_day(at)}',
    _ when at.year == now.toLocal().year => _day(at),
    _ => '${_day(at)} ${at.year}',
  };
  return '$day, $clock';
}

/// Such as "Saturday, 2 January 2027, 18:00", in the time zone of this device.
String longMoment(
  DateTime moment, {
  required bool has24Hours,
  bool withYear = true,
}) {
  final at = moment.toLocal();
  final clock = clockWords(at.hour, at.minute, has24Hours: has24Hours);
  return '${weekdayName(at)}, ${_day(at)}'
      '${withYear ? ' ${at.year}' : ''}, $clock';
}

/// How far [moment] is from [now], such as "in 3 days" or "last year".
String distanceTo(DateTime moment, {required DateTime now}) {
  final isPast = moment.isBefore(now);
  final distance = moment.difference(now).abs();
  String count(int number, String unit) {
    final words = '$number $unit${number == 1 ? '' : 's'}';
    return isPast ? '$words ago' : 'in $words';
  }

  // Someone who reads "in 1 minute" still has that minute, or a part of it.
  final minutes = isPast
      ? distance.inMinutes
      : (distance.inSeconds / Duration.secondsPerMinute).ceil();
  if (minutes == 0) return 'now';
  if (minutes < 60) return count(minutes, 'minute');
  final hours = (minutes / 60).round();
  if (hours < 24) return count(hours, 'hour');
  final from = now.toLocal();
  final to = moment.toLocal();
  final days = daysBetween(from, to).abs();
  // Between 23 and 24 hours can be on the same day, when the clocks change.
  if (days < 14) return count(days == 0 ? 1 : days, 'day');
  if (days < 60) return count((days / 7).round(), 'week');
  if (days < 365) return count((days / 30.44).round(), 'month');
  final years = (to.year - from.year).abs();
  if (years <= 1) return isPast ? 'last year' : 'next year';
  final (first, last) = isPast ? (to, from) : (from, to);
  final isWhole = !DateTime(
    first.year + years,
    first.month,
    first.day,
  ).isAfter(last);
  return count(isWhole ? years : years - 1, 'year');
}

/// Such as "Monday".
String weekdayName(DateTime day) => _dayNames[day.weekday - 1];

/// How many midnights lie between two times of this device.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Such as "18:00" or "6:00 PM".
String clockWords(int hour, int minute, {required bool has24Hours}) =>
    has24Hours
    ? '${_two(hour)}:${_two(minute)}'
    : '${(hour + 11) % 12 + 1}:${_two(minute)} ${hour < 12 ? 'AM' : 'PM'}';

final _typedClock = RegExp(
  r'^(\d{1,2})(?:[:.](\d{2}))? ?(?:([ap])\.?m\.?)?$',
  caseSensitive: false,
);

/// Reads a time of day as people type it, such as "18:00", "6 pm" or "6:30pm". Null if it is
/// none. A number alone is not clear, so it needs minutes, or "am" or "pm".
({int hour, int minute})? readClock(String typed) {
  final match = _typedClock.firstMatch(typed.trim());
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  final minute = int.parse(match[2] ?? '0');
  final half = match[3]?.toLowerCase();
  if (minute > 59) return null;
  if (half == null) {
    if (match[2] == null || hour > 23) return null;
  } else {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  }
  return (hour: hour, minute: minute);
}

/// What a change of the clocks does to a time that someone chose.
enum ClockChange {
  none,

  /// The clocks skip it.
  skipped,

  /// It comes twice, because the clocks go back.
  repeated,
}

/// When the clocks of this device show this day and time. Where they skip it, as long after
/// the change as it would have been. Where it comes twice, the first of the two.
({DateTime moment, ClockChange change}) atClock(
  DateTime day,
  int hour,
  int minute,
) {
  final shown = DateTime.utc(day.year, day.month, day.day, hour, minute);
  // No zone is further than a day from UTC, and none changes its clocks twice in two days.
  DateTime shownWith(Duration offset) => shown.subtract(offset);
  final before = shownWith(
    shown.subtract(const Duration(days: 1)).toLocal().timeZoneOffset,
  );
  final after = shownWith(
    shown.add(const Duration(days: 1)).toLocal().timeZoneOffset,
  );
  bool fits(DateTime moment) {
    final local = moment.toLocal();
    return local.day == shown.day &&
        local.hour == hour &&
        local.minute == minute;
  }

  final change = switch ((fits(before), fits(after))) {
    _ when before == after => ClockChange.none,
    (true, true) => ClockChange.repeated,
    (false, false) => ClockChange.skipped,
    _ => ClockChange.none,
  };
  return (
    moment: fits(before) || !fits(after) ? before : after,
    change: change,
  );
}

/// The next time after [now] that the clocks of this device show [typed]. Null if that is no
/// time of day.
DateTime? nextAt(String typed, DateTime now) {
  final clock = readClock(typed);
  if (clock == null) return null;
  final local = now.toLocal();
  DateTime on(int day) => atClock(
    DateTime.utc(local.year, local.month, day),
    clock.hour,
    clock.minute,
  ).moment;
  final today = on(local.day);
  return today.isAfter(now) ? today : on(local.day + 1);
}

/// Where the week begins on Sunday or Saturday. Everywhere else it is Monday. From Unicode's
/// CLDR.
const _sunday =
    'AG AS BD BR BS BT BW BZ CA CO DM DO ET GT GU HK HN ID IL IN JM JP KE KH KR LA MH MM MO '
    'MT MX MZ NI NP PA PE PH PK PR PT PY SA SG SV TH TT TW UM US VE VI WS YE ZA ZW';
const _saturday = 'AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY';

/// The first day of the week in [country], as in [DateTime.weekday].
int firstWeekday(String? country) {
  if (country == null || country.length != 2) return DateTime.monday;
  if (_sunday.split(' ').contains(country)) return DateTime.sunday;
  if (_saturday.split(' ').contains(country)) return DateTime.saturday;
  return DateTime.monday;
}

/// Such as "3 December".
String _day(DateTime day) => '${day.day} ${monthNames[day.month - 1]}';

String _two(int number) => '$number'.padLeft(2, '0');
