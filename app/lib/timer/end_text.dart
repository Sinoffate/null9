import 'package:material_ui/material_ui.dart';

/// When a timer ends, to follow "ends" or "ended": "at 14:20", "tomorrow at 00:15" or
/// "on Mon, Jan 4 at 00:15".
String endText(BuildContext context, DateTime end, {DateTime? now}) {
  final time = end.toLocal();
  final today = now ?? DateTime.now();
  final clock = 'at ${TimeOfDay.fromDateTime(time).format(context)}';
  // By the calendar, because a day can have 23 or 25 hours.
  bool isDay(int after) => DateUtils.isSameDay(
    time,
    DateTime(today.year, today.month, today.day + after),
  );
  if (isDay(0)) return clock;
  if (isDay(1)) return 'tomorrow $clock';
  // For the minute that "Time is up" stays, when that is over midnight.
  if (isDay(-1)) return 'yesterday $clock';
  return 'on ${MaterialLocalizations.of(context).formatMediumDate(time)} $clock';
}
