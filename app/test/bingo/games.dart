import 'package:null9/bingo/bingo.dart';

const things = [
  'Someone says "It is quiet"',
  'The hero falls into water',
  'A door that will not open',
  'Tess laughs first',
  'A phone has no signal',
  'Rain in a sad scene',
  'They split up',
  'Dax asks who that is',
  'A cat scares someone',
  'The car does not start',
  'Popcorn is spilled',
  'Slow clapping',
];

/// Mako dealt cards of 3 by 3. The fields of the one shown are the first nine [things].
Map<String, Object?> gameJson({
  Set<int> marked = const {},
  bool hasCard = true,
  bool? hasLine,
  Map<int, int> marks = const {},
  int deal = 1,
  int size = 3,
  List<String>? list,
  String judge = 'mako',
  String startedBy = 'mako',
  int? kept,
  int playing = 6,
  List<String>? players = const ['ann', 'mako', 'tess', 'dax'],
  Map<String, List<int>> called = const {},
  List<String> winners = const [],
  String? streamId,
  bool? inCall,
  String? ended,
  String? endedBy,
  String id = 'r1',
  String title = 'Bad horror films',
}) {
  final all = list ?? things;
  Map<String, Object?> thing(int at) => {
    'text': all[at],
    'marks': marks[at] ?? (marked.contains(at) ? 1 : 0),
  };
  return {
    'id': id,
    'kind': 'bingo',
    'text': 'Mako started bingo. Update Null9 to play.',
    'started_by': startedBy,
    'seconds_left': 600,
    'ended': ?ended,
    'ended_by': ?endedBy,
    'stream_id': ?streamId,
    'in_call': ?inCall,
    'title': title,
    'size': size,
    'deal': deal,
    'count': all.length,
    'judge': judge,
    'kept_seconds': ?kept,
    'playing': playing,
    'players': ?players,
    if (hasCard || judge == 'ann')
      'things': [for (var at = 0; at < all.length; at++) thing(at)],
    if (hasCard)
      'your_card': {
        'fields': [for (var at = 0; at < size * size; at++) at],
        'marked': [
          for (var at = 0; at < size * size; at++) marked.contains(at),
        ],
        'has_line': hasLine ?? false,
      },
    'called': [
      for (final MapEntry(:key, :value) in called.entries)
        {
          'user_id': key,
          'line': [for (final at in value) thing(at)],
        },
    ],
    'winners': winners,
  };
}

/// [gameJson], read.
Bingo read(Map<String, Object?> json) => Bingo.fromJson(json)!;

String nameOf(String id) => id[0].toUpperCase() + id.substring(1);
