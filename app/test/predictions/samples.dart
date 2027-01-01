import 'package:null9/api/models.dart';
import 'package:null9/predictions/prediction.dart';

/// The server's answer about a question that Mako asked, with [more] in it.
Json predictionJson([Json more = const {}]) => {
  'id': 'p1',
  'started_by': 'mako',
  'in_call': true,
  'question': 'How long does the boss take?',
  'answers': [
    {'text': 'Under 5 minutes'},
    {'text': '5 to 10 minutes'},
    {'text': 'Longer than that'},
  ],
  'closed': false,
  'seconds_left': 42,
  'guessed': 4,
  'points': 100,
  ...more,
};

/// The same once nobody can guess any more.
Json closedJson([Json more = const {}]) => predictionJson({
  'answers': [
    {'text': 'Under 5 minutes', 'points': 60, 'people': 2},
    {'text': '5 to 10 minutes', 'points': 100, 'people': 3},
    {'text': 'Longer than that', 'points': 40, 'people': 1},
  ],
  'closed': true,
  'guessed': 6,
  ...more,
})..remove('seconds_left');

final heardAt = DateTime(2027, 1, 1, 21);

Prediction read(Json json, {DateTime? at}) =>
    Prediction.fromJson(json, heardAt: at ?? heardAt)!;

String nameOf(String id) => '${id[0].toUpperCase()}${id.substring(1)}';
