import '../files/file_saver.dart';
import '../times/moment.dart';
import 'incident.dart';
import 'incident_words.dart';

/// Something that is left to do, with the name of whoever does it.
typedef LeftToDo = ({String title, String? person});

/// The message that tells how something broke and works again. Apps that know nothing of it
/// show it as it is, so the times stand in it too.
String writeUpBody({
  required String line,
  required DateTime beganAt,
  required DateTime endedAt,
  required String text,
}) => [
  wasWrong(line),
  '${writeMoment(beganAt)} to ${writeMoment(endedAt)}, '
      '${howLong(endedAt.difference(beganAt))}',
  if (text.isNotEmpty) ...['', text],
].join('\n');

/// What someone can write under the two lines at the top, so that all of it fits in a message.
const longestText = 7500;

final _times = RegExp(
  '^${momentPattern.pattern} to ${momentPattern.pattern}, [a-z0-9 ]+\$',
);

/// Takes [writeUpBody] apart, without the line with the times. Whatever else someone put
/// there stays in the text.
({String title, String text}) readWriteUp(String body) {
  final lines = body.split('\n');
  final hasTimes = lines.length > 1 && _times.hasMatch(lines[1]);
  return (
    title: lines.first.trim(),
    text: lines.skip(hasTimes ? 2 : 1).join('\n').trim(),
  );
}

/// What turns text around or can't be seen.
final _tricks = RegExp(
  r'[\x00-\x08\x0B-\x1F\x7F-\x9F\u061C\u200E\u200F\u2028-\u202E\u2066-\u2069]',
);

/// The write-up as plain text, made on this device.
String writeUpFile({
  required String line,
  required DateTime beganAt,
  required DateTime endedAt,
  required String? inCharge,
  required String text,
  required List<TimelineEntry> entries,
  required List<LeftToDo> tasks,
  required String? Function(String id) nameOf,
  required bool has24Hours,
}) {
  String when(DateTime at) {
    final clock = clockOf(at, has24Hours: has24Hours);
    return isSameDay(at, beganAt) ? clock : '${_day(at, beganAt)}, $clock';
  }

  return [
    wasWrong(line),
    '',
    spanText(beganAt, endedAt, has24Hours: has24Hours),
    if (inCharge != null) '$inCharge was in charge',
    if (text.isNotEmpty) ...['', 'What happened', '', text],
    if (entries.isNotEmpty) ...[
      '',
      'The timeline',
      '',
      for (final entry in entries)
        [
          '${when(entry.at)} ',
          entryText(entry, line: line, nameOf: nameOf),
          if (entrySource(entry) case final source?) '($source)',
        ].join(' '),
    ],
    if (tasks.isNotEmpty) ...[
      '',
      'What is left to do',
      '',
      for (final task in tasks)
        '- ${task.title} (${task.person ?? 'nobody has it'})',
    ],
    '',
  ].join('\n').replaceAll(_tricks, '');
}

String _day(DateTime at, DateTime beside) =>
    '${at.day} ${monthNames[at.month - 1]}'
    '${at.year == beside.year ? '' : ' ${at.year}'}';

/// What to call the file, such as "Minecraft was down, 2027-01-02.txt".
String writeUpFileName(String line, DateTime beganAt) => safeFileName(
  '${wasWrong(line).replaceAll(RegExp(r'[/\\]'), '-')}, '
  '${beganAt.toIso8601String().substring(0, 10)}.txt',
);
