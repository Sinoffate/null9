import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';

/// "today", "tomorrow" or "on 3 January".
String _dayText(DateTime day) {
  final now = DateTime.now();
  if (DateUtils.isSameDay(day, now)) return 'today';
  if (DateUtils.isSameDay(day, DateTime(now.year, now.month, now.day + 1))) {
    return 'tomorrow';
  }
  return 'on ${dayInWords(day, withYear: day.year != now.year)}';
}

String _clock(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

/// When a poll ends or ended, as in "Ends tomorrow, 14:20".
String endText(BuildContext context, DateTime end, {required bool isOver}) {
  final day = _dayText(end);
  // Nobody needs the minute of a day long ago.
  if (isOver && day != 'today') return 'Ended $day';
  return '${isOver ? 'Ended' : 'Ends'} $day, ${_clock(context, end)}';
}

/// The same for a poll that is not sent yet, as in "tomorrow at 14:20".
String endingText(BuildContext context, int minutes) {
  final end = DateTime.now().add(Duration(minutes: minutes));
  return '${_dayText(end)} at ${_clock(context, end)}';
}
