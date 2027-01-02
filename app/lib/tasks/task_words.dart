import 'package:material_ui/material_ui.dart';

import '../message_body/spoilers.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart' show dayInWords;
import '../streamer_mode/streamer_mode.dart';
import '../times/moment.dart';
import 'task.dart';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// How many days [day] is after today.
int _daysAhead(DateTime day, DateTime now) => DateTime.utc(
  day.year,
  day.month,
  day.day,
).difference(DateTime.utc(now.year, now.month, now.day)).inDays;

/// Such as "Friday" or "8 January".
String dayName(DateTime day, DateTime now) => switch (_daysAhead(day, now)) {
  0 => 'today',
  1 => 'tomorrow',
  > 1 && < 7 => _weekdays[day.weekday - 1],
  _ => dayInWords(day, withYear: day.year != now.year),
};

/// When a task is or was to be done, such as "By Friday". A day that is over only says so.
String dueText(DateTime day, DateTime now) => _daysAhead(day, now) < 0
    ? 'Was for ${dayInWords(day, withYear: day.year != now.year)}'
    : 'By ${dayName(day, now)}';

/// Such as "Done today".
String doneText(DateTime at, DateTime now) => _daysAhead(at, now) == 0
    ? 'Done today'
    : 'Done ${dayInWords(at, withYear: at.year != now.year)}';

/// The days that are one press away: tomorrow and the end of the week, or its start when
/// the end is too close.
List<DateTime> closeDays(DateTime now) {
  DateTime after(int days) => DateTime(now.year, now.month, now.day + days);
  final toFriday = (DateTime.friday - now.weekday) % 7;
  final toMonday = (DateTime.monday - now.weekday) % 7;
  return [after(1), after(toFriday > 1 ? toFriday : toMonday)];
}

/// What stands in place of a title that is gone. Null while there is one.
String? titleGone(Task task) => task.title.isNotEmpty
    ? null
    : task.isMessageDeleted
    ? 'Title gone with its message'
    : 'Title gone with the account that wrote it';

/// The title as it may be shown now.
String titleOf(BuildContext context, Task task) =>
    titleGone(task) ?? StreamerScope.safeText(context, task.title);

/// Someone's name in a sentence.
String nameOrYou(String? id, String? name, String ownId) =>
    id == ownId ? 'you' : name ?? 'someone';

/// The first line of a message, short enough for a task.
String titleFrom(Message message, String? Function(String id) nameOf) {
  // Everyone reads the title, wherever they are.
  final line =
      withoutMomentMarks(readMentions(withoutSpoilers(message.body), nameOf))
          .split('\n')
          .map((line) => line.trim())
          .firstWhere((line) => line.isNotEmpty, orElse: () => '');
  return line.runes.length <= longestTask
      ? line
      : String.fromCharCodes(line.runes.take(longestTask)).trimRight();
}

/// What to say when a change to a task did not work out.
String taskProblem(ApiException error) => switch (error.problem) {
  ApiProblem.offline => 'Not saved. Check your connection and try again.',
  ApiProblem.notFound => 'This task is gone, or you can no longer see it.',
  _ => error.message,
};
