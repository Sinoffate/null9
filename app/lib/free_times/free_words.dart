import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/mentions.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../times/moment.dart' show daysBetween, weekdayName;
import '../times/read_moments.dart';
import 'free_times.dart';

const freeIcon = Icons.event_available_outlined;

/// What the question of [message] is for, as plain words.
String titleOf(BuildContext context, Session session, Message message) =>
    StreamerScope.safeText(
      context,
      readMoments(
        readMentions(message.words, session.usernameOf),
        isLocal: session.triesLater,
      ),
    );

/// Such as "Friday, 8 January", on this device.
String dayText(DateTime day) {
  final local = day.toLocal();
  return '${weekdayName(local)}, ${dayInWords(local)}';
}

String clockText(BuildContext context, DateTime time) =>
    timeOf(context, time.toLocal());

/// The end of something: midnight is 24:00 there, if the clock has 24 hours.
String endText(BuildContext context, DateTime end) {
  final local = end.toLocal();
  return local.hour == 0 &&
          local.minute == 0 &&
          MediaQuery.alwaysUse24HourFormatOf(context)
      ? '24:00'
      : timeOf(context, local);
}

/// Such as "20:00 to 22:30".
String hoursText(BuildContext context, List<AskedDay> days, Stretch time) {
  final day = days[time.day];
  return '${clockText(context, day.at(time.from))} to '
      '${endText(context, day.at(time.to))}';
}

/// Such as "Friday, 20:00 to 22:30".
String timeText(
  BuildContext context,
  List<AskedDay> days,
  Stretch time, {
  bool withDate = false,
}) {
  final start = days[time.day].at(time.from).toLocal();
  final day = withDate
      ? '${weekdayName(start).substring(0, 3)} ${dayInWords(start)}'
      : weekdayName(start);
  return '$day, ${hoursText(context, days, time)}';
}

/// Such as "5 to 10 January", or "5, 7 and 9 January".
String daysText(List<AskedDay> asked) {
  final days = <DateTime>[];
  for (final day in asked) {
    final local = day.startsAt.toLocal();
    if (days.isEmpty || daysBetween(days.last, local) != 0) days.add(local);
  }
  final first = days.first, last = days.last;
  if (days.length == 1) return dayInWords(first);
  final isRow = daysBetween(first, last) == days.length - 1;
  final isOneMonth = first.month == last.month && first.year == last.year;
  String text(DateTime day) =>
      isOneMonth && day != last ? '${day.day}' : dayInWords(day);
  if (!isRow && days.length > 3) {
    return '${days.length} days from ${text(first)} to ${text(last)}';
  }
  if (isRow && days.length > 2) return '${text(first)} to ${text(last)}';
  return '${days.take(days.length - 1).map(text).join(', ')} and ${text(last)}';
}

/// The days and hours that people are asked about.
String askedText(BuildContext context, List<AskedDay> days) => [
  daysText(days),
  if (DayTable(days).sameHours != null)
    hoursText(context, days, Stretch(0, 0, days.first.halfHours)),
].join(', ');

/// What is left to say about someone who can't for all of a time: "if need be, until 22:00".
String partText(
  BuildContext context,
  List<AskedDay> days,
  Stretch time,
  Partly part,
) {
  final when = part.when;
  final day = days[time.day];
  return [
    if (part.isIfNeedBe) 'if need be',
    if (!part.isWhole)
      if (when == null)
        'for a part of it'
      else if (when.from == time.from)
        'until ${endText(context, day.at(when.to))}'
      else if (when.to == time.to)
        'from ${clockText(context, day.at(when.from))}'
      else
        hoursText(context, days, when),
  ].join(', ');
}

/// Such as "5 free, 1 if need be".
String countText(int free, int ifNeedBe) => [
  if (free > 0 || ifNeedBe == 0) '$free free',
  if (ifNeedBe > 0) '$ifNeedBe if need be',
].join(', ');

String answeredText(FreeTimes times) => switch (times.answered) {
  0 => 'Nobody answered yet',
  1 when times.isMine => 'You answered',
  2 when times.isMine => 'You and 1 other answered',
  final all when times.isMine => 'You and ${all - 1} others answered',
  1 => '1 person answered',
  final all => '$all people answered',
};

/// Such as "Priya, Bash and 3 more".
String namesText(List<String> names) => switch (names) {
  [] => '',
  [final one] => one,
  [final one, final two] => '$one and $two',
  [final one, final two, ...final more] => '$one, $two and ${more.length} more',
};

/// What the clocks do on one of the days.
String clockNoteText(BuildContext context, ClockNote note) {
  final time = TimeOfDay(hour: note.hour, minute: note.minute).format(context);
  final day = dayInWords(note.day);
  return note.goBack
      ? 'The clocks go back on $day. $time stands there twice, first in summer time.'
      : 'The clocks go forward on $day. There is no $time.';
}
