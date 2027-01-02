import 'run.dart';

/// A time as the timer shows it, such as 12:31.4. It is cut off after the tenths and never
/// rounded up, as on any stopwatch.
String runTime(Duration time) => _text(_tenths(time), hasMinutes: true);

/// How far [time] is behind [best], such as +1.4, or ahead of it, such as −3.1. It is the
/// difference between the two times as [runTime] shows them.
String runDifference(Duration time, Duration best) {
  final tenths = _tenths(time) - _tenths(best);
  final sign = switch (tenths) {
    > 0 => '+',
    < 0 => '−',
    _ => '',
  };
  return '$sign${_text(tenths.abs(), hasMinutes: false)}';
}

int _tenths(Duration time) => time.inMilliseconds ~/ 100;

String _text(int tenths, {required bool hasMinutes}) {
  final seconds = tenths ~/ 10 % 60;
  final minutes = tenths ~/ 600 % 60;
  final hours = tenths ~/ 36000;
  String two(int number) => '$number'.padLeft(2, '0');
  final end = '.${tenths % 10}';
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}$end';
  if (minutes > 0 || hasMinutes) return '$minutes:${two(seconds)}$end';
  return '$seconds$end';
}

/// [runTime] for a screen reader, such as "9 minutes 48".
String runTimeInWords(Duration time) => _inWords(_tenths(time));

/// A split that is done, for a screen reader.
String splitInWords(String name, Duration time, Duration? best) => [
  name,
  runTimeInWords(time),
  if (best != null)
    switch (_tenths(time) - _tenths(best)) {
      0 => 'as fast as your best',
      final late && > 0 => '${_inWords(late)} behind',
      final early => '${_inWords(-early)} ahead',
    },
].join(', ');

String _inWords(int tenths) {
  final seconds = [
    '${tenths ~/ 10 % 60}',
    if (tenths % 10 > 0) '${tenths % 10}',
  ].join('.');
  final minutes = tenths ~/ 600 % 60;
  final hours = tenths ~/ 36000;
  String count(Object number, String one) =>
      '$number $one${'$number' == '1' ? '' : 's'}';
  return [
    if (hours > 0) count(hours, 'hour'),
    if (minutes > 0 || hours > 0 && seconds != '0') count(minutes, 'minute'),
    if (hours == 0 && minutes == 0)
      count(seconds, 'second')
    else if (seconds != '0')
      seconds,
  ].join(' ');
}

/// What the person posts about a run that is done. [run] has the best times from before.
String runAsMessage(Run run, List<Duration> times) => [
  '${run.name} in ${runTime(times.last)}',
  if (run.best case final best?) 'Best before: ${runTime(best)}',
  for (final (at, split) in run.splits.indexed)
    [
      runTime(times[at]),
      if (run.bests[at] case final best?) '(${runDifference(times[at], best)})',
      split,
    ].join(' '),
].join('\n');
