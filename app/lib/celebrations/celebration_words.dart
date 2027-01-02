import '../times/moment.dart' show monthNames;
import 'celebration.dart';

/// Such as "30 December".
String dayOfYear(int month, int day) => '$day ${monthNames[month - 1]}';

/// Such as "3 years in Cozy", or what the person wrote about their day.
String whyCelebrated(CelebratedPerson person, String serverName) =>
    switch (person) {
      CelebratedPerson(:final words?) => words,
      CelebratedPerson(years: 1) => '1 year in $serverName',
      CelebratedPerson(:final years?) => '$years years in $serverName',
      _ => '',
    };

String celebrationTitle(Celebration about) =>
    'Celebrating today, ${dayOfYear(about.month, about.day)}';

/// All of it as text, for someone who copies it.
String celebrationText(Celebration about, String serverName) => [
  celebrationTitle(about),
  for (final person in about.people)
    '${person.name}: ${whyCelebrated(person, serverName)}',
].join('\n');
