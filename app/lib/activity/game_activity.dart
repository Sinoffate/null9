import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How many are in someone's group in a game, and how many fit.
typedef Party = ({int size, int max});

/// What a game says about itself, besides its name.
@immutable
class GameDetails {
  const GameDetails({this.details, this.state, this.party});

  final String? details;
  final String? state;
  final Party? party;

  bool get isEmpty => details == null && state == null && party == null;

  @override
  bool operator ==(Object other) =>
      other is GameDetails &&
      other.details == details &&
      other.state == state &&
      other.party == party;

  @override
  int get hashCode => Object.hash(details, state, party);
}

/// Which game someone plays, as others on their servers see it.
@immutable
class GameActivity {
  const GameActivity({
    required this.name,
    required this.since,
    this.more = const GameDetails(),
  });

  factory GameActivity.fromJson(Json json) => GameActivity(
    name: json['name'] as String,
    since: DateTime.fromMillisecondsSinceEpoch((json['since'] as int) * 1000),
    more: GameDetails(
      details: json['details'] as String?,
      state: json['state'] as String?,
      party: switch (json['party']) {
        [final int size, final int max] => (size: size, max: max),
        _ => null,
      },
    ),
  );

  final String name;
  final DateTime since;
  final GameDetails more;

  Json toJson() => {
    'name': name,
    'details': ?more.details,
    'state': ?more.state,
    if (more.party case (:final size, :final max)) 'party': [size, max],
    'since': since.millisecondsSinceEpoch ~/ 1000,
  };

  @override
  bool operator ==(Object other) =>
      other is GameActivity &&
      other.name == name &&
      other.since == since &&
      other.more == more;

  @override
  int get hashCode => Object.hash(name, since, more);
}

/// The most characters of any text about a game. The server allows no more.
const _mostCharacters = 128;

/// Characters that nobody can see. The server refuses text with these in it.
final _hidden = RegExp(
  '['
  r'\p{C}\p{Zl}\p{Zp}\u034F\u115F\u1160\u17B4\u17B5\u180B-\u180F\u2800\u3164'
  r'\uFE00-\uFE0F\uFFA0\uFFF0-\uFFFC\u{13430}-\u{13442}\u{16FE4}\u{1D159}'
  r'\u{E0000}-\u{E0FFF}'
  ']',
  unicode: true,
);
final _spaces = RegExp(r'\s+');

/// [text] from a game or a file as one line that the server takes. Null if nothing is left.
String? tidyLine(Object? text, {int most = _mostCharacters}) {
  // Enough for what is kept, however long it is.
  if (text is! String) return null;
  final start = text.length > 2000 ? text.substring(0, 2000) : text;
  final line = start.replaceAll(_spaces, ' ').replaceAll(_hidden, '').trim();
  if (line.isEmpty) return null;
  if (line.runes.length <= most) return line;
  return '${String.fromCharCodes(line.runes.take(most - 1)).trimRight()}…';
}
