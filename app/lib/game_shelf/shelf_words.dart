import 'package:material_ui/material_ui.dart';

import '../permissions/models.dart' show Role;
import '../permissions/names.dart' show listed;
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart' show dayInWords;
import '../state/session.dart';
import 'shelf.dart';

const gamesIcon = Icons.videogame_asset_outlined;

const _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// How many days ago [time] was, by the calendar.
int _daysAgo(DateTime time, DateTime now) => DateTime.utc(
  now.year,
  now.month,
  now.day,
).difference(DateTime.utc(time.year, time.month, time.day)).inDays;

/// Such as "today", "on Monday" or "on 12 December".
String shelfDay(DateTime time, {DateTime? now}) {
  final today = now ?? DateTime.now();
  return switch (_daysAgo(time, today)) {
    <= 0 => 'today',
    1 => 'yesterday',
    < 7 => 'on ${_days[time.weekday - 1]}',
    _ => 'on ${dayInWords(time, withYear: time.year != today.year)}',
  };
}

/// Such as "Today, 18:02" or "12 December, 20:40".
String shelfTime(BuildContext context, DateTime time, {DateTime? now}) {
  final day = shelfDay(time, now: now);
  final name = day.startsWith('on ') ? day.substring(3) : day;
  return '${name[0].toUpperCase()}${name.substring(1)}, '
      '${timeOf(context, time)}';
}

/// The same inside a sentence.
String shelfTimeWithin(BuildContext context, DateTime time) {
  final text = shelfTime(context, time);
  return text.startsWith(RegExp('Today|Yesterday'))
      ? '${text[0].toLowerCase()}${text.substring(1)}'
      : text;
}

/// Who made a change, by the name that they have now.
String shelfAuthor(Session session, ShelfChange change) =>
    change.by == session.account.id
    ? 'you'
    : session.memberOf(change.by)?.displayName ?? change.byName;

/// The names of some roles, the highest first. Those that are gone open nothing, so they
/// don't show.
List<String> shelfRoles(List<Role> roles, Iterable<String> ids) => [
  for (final role in roles)
    if (ids.contains(role.id)) role.name,
];

/// Who can read something, such as "Only Lead and Builder". Null if everyone can.
String? closedText(List<Role> roles, List<String>? ids) {
  if (ids == null) return null;
  final names = shelfRoles(roles, ids);
  return switch (names.length) {
    0 => 'Only people who may edit the shelf',
    > 2 => 'Only ${names.length} roles',
    _ => 'Only ${listed(names)}',
  };
}
