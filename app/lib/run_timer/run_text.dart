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
