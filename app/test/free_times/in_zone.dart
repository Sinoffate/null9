import 'dart:convert';
import 'dart:io';

import 'package:null9/free_times/free_times.dart';

/// Answers what `free_times.dart` says in the time zone of this program, because one program
/// can't change its own. Used by free_times_test.dart.
void main() {
  final asked = jsonDecode(stdin.readLineSync()!) as Map<String, dynamic>;
  final days = switch (asked) {
    {'dates': final List dates, 'from': final int from, 'to': final int to} =>
      daysAt(
        [for (final date in dates) DateTime.parse('${date}T00:00:00Z')],
        from,
        to,
      ),
    _ => [
      for (final day in asked['days'] as List)
        AskedDay.fromJson(day as Map<String, dynamic>),
    ],
  };
  final table = DayTable(days);
  stdout.write(
    jsonEncode({
      'days': [for (final day in days) day.toJson()],
      'rows': [
        for (final row in table.rows)
          '${row.daysLater > 0 ? '+${row.daysLater} ' : ''}'
              '${row.hour}:${'${row.minute}'.padLeft(2, '0')}'
              '${row.isSecond ? ' again' : ''} '
              '${row.places.map((place) => place ?? '-').join(' ')}',
      ],
      'notes': [
        for (final note in table.clockNotes)
          '${note.goBack ? 'back' : 'forward'} on ${note.day.day}, '
              '${note.hour}:${'${note.minute}'.padLeft(2, '0')}',
      ],
      'hours': switch (table.sameHours) {
        (:final from, :final to) => [from, to],
        null => null,
      },
    }),
  );
}
