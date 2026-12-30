import 'dart:convert';
import 'dart:io';

import 'package:null9/times/moment.dart';

/// Answers what `moment.dart` says in the time zone of this program, because one program
/// can't change its own. Used by moment_test.dart.
void main() {
  final asked = jsonDecode(stdin.readLineSync()!) as List;
  stdout.write(
    jsonEncode([
      for (final one in asked.cast<Map<String, Object?>>())
        if (one['clock'] case [
          final int year,
          final int month,
          final int day,
          final int hour,
          final int minute,
        ])
          _atClock(DateTime.utc(year, month, day), hour, minute)
        else
          shortMoment(
            DateTime.parse(one['moment']! as String),
            now: DateTime.parse(one['now']! as String),
            has24Hours: true,
          ),
    ]),
  );
}

String _atClock(DateTime day, int hour, int minute) {
  final (:moment, :change) = atClock(day, hour, minute);
  final local = moment.toLocal();
  return '${momentWords(moment)}, ${change.name}, '
      '${clockWords(local.hour, local.minute, has24Hours: true)}';
}
