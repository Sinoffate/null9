import 'package:null9/pick_ban/pick_ban.dart';

const names = [
  'Old Harbor',
  'Glassworks',
  'Cold Storage',
  'Viaduct',
  'Monastery',
  'Sunken Mall',
  'Rooftops',
];

/// As in the drawing: Mako, Tess and Vee against Ann, Orrin and Dax, for three maps.
/// [chosen] has the place of each name that is settled. Null in [by] is chance.
Map<String, Object?> gameJson({
  List<int> chosen = const [3, 6, 1],
  Set<int> byChance = const {},
  int secondsLeft = 18,
  int startsIn = 0,
  int? waits,
  int? looksAt,
  int? freeIn,
  String decides = 'ann',
  int? last,
  String? ended,
  String? endedBy,
  String id = 'r1',
}) {
  const kinds = ['ban', 'ban', 'pick', 'pick', 'ban', 'ban'];
  return {
    'id': id,
    'kind': 'pick_and_ban',
    'text': 'Mako started pick and ban',
    'started_by': 'mako',
    'seconds_left': secondsLeft,
    'ended': ended,
    'ended_by': endedBy,
    'names': names,
    'teams': [
      {
        'people': ['mako', 'tess', 'vee'],
        'decides': 'mako',
        'free_in': null,
      },
      {
        'people': ['ann', 'orrin', 'dax'],
        'decides': decides,
        'free_in': freeIn,
      },
    ],
    'steps': [
      for (final (at, kind) in kinds.indexed)
        {
          'what': kind,
          'team': at % 2,
          'name': at < chosen.length ? chosen[at] : null,
          'by': at < chosen.length && !byChance.contains(at)
              ? (at.isEven ? 'mako' : 'ann')
              : null,
        },
    ],
    'has_last': true,
    'last': last,
    'current': chosen.length < kinds.length && ended == null
        ? chosen.length
        : null,
    'step_seconds': 30,
    'starts_in': startsIn,
    'waits': waits,
    'looks_at': looksAt,
  };
}

PickBan gameWith({
  List<int> chosen = const [3, 6, 1],
  Set<int> byChance = const {},
  int secondsLeft = 18,
  int startsIn = 0,
  int? waits,
  int? looksAt,
  int? freeIn,
  String decides = 'ann',
  int? last,
  String? ended,
  String? endedBy,
  String id = 'r1',
}) => PickBan.fromJson(
  gameJson(
    chosen: chosen,
    byChance: byChance,
    secondsLeft: secondsLeft,
    startsIn: startsIn,
    waits: waits,
    looksAt: looksAt,
    freeIn: freeIn,
    decides: decides,
    last: last,
    ended: ended,
    endedBy: endedBy,
    id: id,
  ),
)!;

PickBan get finished => gameWith(
  chosen: const [3, 6, 1, 2, 0, 5],
  last: 4,
  ended: 'finished',
  secondsLeft: 0,
);

String nameOf(String id) => id[0].toUpperCase() + id.substring(1);
