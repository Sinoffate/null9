import '../api/models.dart';
import '../message_body/spoilers.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart' show dayInWords;
import '../times/moment.dart';
import '../times/read_moments.dart';
import 'incident.dart';

String _count(int number, String unit) =>
    '$number $unit${number == 1 ? '' : 's'}';

/// Such as "26 minutes" or "2 hours 5 minutes".
String howLong(Duration time) {
  final minutes = time.inMinutes;
  if (minutes < 1) return 'less than a minute';
  final (large, small) = minutes < Duration.minutesPerDay
      ? ((time.inHours, 'hour'), (minutes % 60, 'minute'))
      : ((time.inDays, 'day'), (time.inHours % 24, 'hour'));
  return [
    for (final (number, unit) in [large, small])
      if (number > 0) _count(number, unit),
  ].join(' ');
}

/// Such as "14:05".
String clockOf(DateTime at, {required bool has24Hours}) =>
    clockWords(at.hour, at.minute, has24Hours: has24Hours);

bool isSameDay(DateTime one, DateTime other) =>
    one.year == other.year && one.month == other.month && one.day == other.day;

/// Such as "Today, 14:05 to 14:31, 26 minutes". Without [now], the day has its year.
String spanText(
  DateTime from,
  DateTime to, {
  DateTime? now,
  bool saysToday = true,
  required bool has24Hours,
}) {
  String clock(DateTime at) => clockOf(at, has24Hours: has24Hours);
  String day(DateTime at) => dayInWords(at, withYear: at.year != now?.year);
  final took = howLong(to.difference(from));
  if (!isSameDay(from, to)) {
    return '${day(from)}, ${clock(from)} to ${day(to)}, ${clock(to)}, $took';
  }
  final times = '${clock(from)} to ${clock(to)}, $took';
  if (now == null || !isSameDay(from, now)) return '${day(from)}, $times';
  return saysToday ? 'Today, $times' : times;
}

/// What someone said is wrong, once it is over: "Minecraft is down" becomes "Minecraft was
/// down". Anything else stays as it is.
String wasWrong(String line) => line.replaceFirstMapped(
  RegExp(r'\b(is|are)\b'),
  (match) => match[1] == 'is' ? 'was' : 'were',
);

/// Whether only the place of an entry is left.
bool isGone(TimelineEntry entry) => switch (entry.kind) {
  EntryKind.message => entry.message?.isDeleted ?? true,
  EntryKind.words => entry.words.isEmpty,
  _ => false,
};

/// What an entry says, in one line. It is as untrusted as a message. [line] is what is wrong.
String entryText(
  TimelineEntry entry, {
  required String line,
  required String? Function(String id) nameOf,
}) {
  final by = entry.addedByName ?? 'Someone';
  return switch (entry.kind) {
    EntryKind.opened => 'Something broke: $line',
    EntryKind.takenOver => '$by is in charge',
    EntryKind.ended => 'It works again',
    EntryKind.openedAgain => 'It is broken again',
    EntryKind.message when isGone(entry) => 'This message was deleted',
    EntryKind.message => _lineOf(entry.message!, nameOf),
    EntryKind.words when isGone(entry) =>
      'The account that wrote this was deleted',
    EntryKind.words => entry.words,
    null => 'Something that a newer Null9 knows',
  };
}

String _lineOf(Message message, String? Function(String id) nameOf) {
  final text = readMoments(
    readMentions(withoutSpoilers(message.words), nameOf),
    isLocal: true,
  ).split(RegExp(r'\s+')).where((word) => word.isNotEmpty).join(' ');
  return text.isNotEmpty ? text : message.files.firstOrNull?.name ?? 'A file';
}

/// Where an entry comes from. Null where there is nothing to add.
String? entrySource(TimelineEntry entry) {
  final by = entry.addedByName ?? 'Someone';
  return switch (entry.kind) {
    _ when isGone(entry) => null,
    EntryKind.opened => switch (entry.personName) {
      final person? when person != entry.addedByName =>
        '$by opened it, and put $person in charge',
      _ => '$by opened it',
    },
    EntryKind.ended => '$by ended it',
    EntryKind.openedAgain => '$by opened it again',
    EntryKind.message => 'From a message of ${entry.message!.authorName}',
    EntryKind.words => '$by typed it',
    EntryKind.takenOver || null => null,
  };
}
