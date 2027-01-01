import 'package:material_ui/material_ui.dart';

import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import 'planned_event.dart';

const eventsIcon = Icons.event_outlined;

DateTime _dayAfter(DateTime time) =>
    DateTime(time.year, time.month, time.day + 1);

/// Whether [time] is on the day of [now] or on one before it.
bool isByToday(DateTime time, DateTime now) => time.isBefore(_dayAfter(now));

/// Such as "Today", "Tomorrow" or "Fri, 8 January".
String dayText(DateTime day, DateTime now) {
  if (DateUtils.isSameDay(day, now)) return 'Today';
  if (DateUtils.isSameDay(day, _dayAfter(now))) return 'Tomorrow';
  return '${shortWeekday(day)}, ${dayInWords(day)}';
}

String shortWeekday(DateTime day) =>
    const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][day.weekday - 1];

/// Such as "6 hours".
String lengthText(Duration length) {
  // Never too early.
  final minutes = (length.inSeconds / 60).ceil();
  if (minutes < 60) return minutes <= 1 ? 'a minute' : '$minutes minutes';
  final hours = (minutes / 60).round();
  return hours == 1 ? 'an hour' : '$hours hours';
}

/// [time] as it stands beside another one, with its day only if that is another day.
String _beside(BuildContext context, DateTime time, DateTime other) {
  final clock = timeOf(context, time);
  return DateUtils.isSameDay(time, other)
      ? clock
      : '${dayInWords(time)}, $clock';
}

/// When [event] is. Leaves out the day where that stands beside it already.
String eventTimeText(
  BuildContext context,
  PlannedEvent event,
  DateTime now, {
  required bool hasDay,
}) {
  final PlannedEvent(:startsAt, :endsAt, :oldStartsAt) = event;
  final clock = timeOf(context, startsAt);
  final until = endsAt == null
      ? null
      : 'until ${_beside(context, endsAt, event.isRunning(now) ? now : startsAt)}';
  if (event.isRunning(now)) {
    return ['Since ${_beside(context, startsAt, now)}', ?until].join(', ');
  }
  return [
    if (hasDay) '${dayText(startsAt, now)} at $clock' else clock,
    ?until,
    if (event.isCalledOff || !now.isBefore(startsAt))
      ...[]
    else if (oldStartsAt != null)
      'no longer ${_beside(context, oldStartsAt, startsAt)}'
    else if (endsAt == null && DateUtils.isSameDay(startsAt, now))
      'in ${lengthText(startsAt.difference(now))}',
  ].join(', ');
}

/// When a planned stream starts and who streams, to go before the name of the channel. The
/// day stands beside it.
String streamTimeText(
  BuildContext context,
  Session session,
  PlannedEvent event,
  DateTime now,
) {
  final PlannedEvent(:startsAt, :oldStartsAt, :madeBy) = event;
  final clock = timeOf(context, startsAt);
  final time = [
    if (DateUtils.isSameDay(startsAt, now)) 'Today',
    clock,
    if (oldStartsAt != null && !event.isCalledOff && now.isBefore(startsAt))
      'no longer ${_beside(context, oldStartsAt, startsAt)}',
  ].join(', ');
  final who = switch (madeBy) {
    null => null,
    final id when id == session.account.id => '${session.nameOf(id)} (you)',
    final id => session.nameOf(id),
  };
  return who == null ? '$time, in' : '$time. $who, in';
}

/// When the person's next event starts, for the list of channels.
String nextEventText(BuildContext context, PlannedEvent event, DateTime now) {
  if (event.isRunning(now)) return 'Now';
  final clock = timeOf(context, event.startsAt);
  final isSoon = event.startsAt.isBefore(_dayAfter(_dayAfter(now)));
  final day = isSoon
      ? dayText(event.startsAt, now)
      : MaterialLocalizations.of(context).formatShortMonthDay(event.startsAt);
  return '$day, $clock';
}

/// Who called [event] off.
String calledOffText(Session session, PlannedEvent event) =>
    switch (event.calledOffBy) {
      null => 'It was called off',
      final id when id == session.account.id => 'You called it off',
      final id => '${session.nameOf(id)} called it off',
    };

/// How many said yes. To a stream, that means that they want to be reminded.
String peopleText(int count, {bool isStream = false}) => switch (count) {
  0 when isStream => 'Nobody has asked to be reminded yet',
  1 when isStream => '1 person wants to watch',
  _ when isStream => '$count people want to watch',
  0 => 'Nobody has said yes yet',
  1 => '1 person is coming',
  _ => '$count people are coming',
};

/// Such as "Mako, Tess and 2 more are there". Null for nobody.
String? whoIsThere(List<String> names) => switch (names) {
  [] => null,
  [final one] => '$one is there',
  [final one, final two] => '$one and $two are there',
  [final one, final two, final three] => '$one, $two and $three are there',
  [final one, final two, ...final others] =>
    '$one, $two and ${others.length} more are there',
};
