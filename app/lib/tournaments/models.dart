import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// As on the server.
const mostEntrants = 32;
const fewestEntrants = 2;
const mostInTeam = 20;
const mostScore = 1000000;
const longestTitle = 100;

/// Of a team, or a guest.
const longestName = 40;

enum TournamentKind {
  /// A bracket. Whoever loses a match is out.
  loserIsOut('knockout'),

  /// A table. Everyone plays everyone once.
  everyone('everyone');

  const TournamentKind(this.name);

  /// What the server calls it.
  final String name;

  /// Null for a kind that this version of the app does not know.
  static TournamentKind? read(Object? name) =>
      values.where((kind) => kind.name == name).firstOrNull;
}

/// A person, a team, or a guest without an account.
@immutable
class Entrant {
  const Entrant({this.name, this.userIds = const []});

  Entrant.fromJson(Json json)
    : name = json['name'] as String?,
      userIds = [for (final id in json['user_ids'] as List) id as String];

  /// Null for one person, who is shown with their own name.
  final String? name;

  /// Those who left or took themselves out are missing.
  final List<String> userIds;

  Json toJson() => {'name': ?name, if (userIds.isNotEmpty) 'user_ids': userIds};
}

/// What a tournament and its entry in a list have in common.
@immutable
abstract class TournamentAbout {
  const TournamentAbout({
    required this.id,
    required this.channelId,
    required this.title,
    required this.kind,
    required this.madeBy,
    this.playersReport = false,
  });

  TournamentAbout.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      title = json['title'] as String,
      kind =
          TournamentKind.read(json['kind']) ??
          (throw const FormatException('Unknown kind')),
      madeBy = json['made_by'] as String,
      playersReport = json['players_report'] as bool;

  final String id;
  final String channelId;
  final String title;
  final TournamentKind kind;
  final String madeBy;

  /// Whether the two sides of a match may enter its result themselves.
  final bool playersReport;
}

/// One entry of the list.
class TournamentSummary extends TournamentAbout {
  const TournamentSummary({
    required super.id,
    required super.channelId,
    required super.title,
    required super.kind,
    required super.madeBy,
    super.playersReport,
    required this.entrants,
    required this.matches,
    this.played = 0,
    this.isOver = false,
    this.winners = const [],
    this.ownOpponent,
  });

  TournamentSummary.fromJson(super.json)
    : entrants = json['entrants'] as int,
      matches = json['matches'] as int,
      played = json['played'] as int,
      isOver = json['is_over'] as bool,
      winners = listOf(json['winners'], Entrant.fromJson),
      ownOpponent = switch (json['own_next']) {
        final Json next => Entrant.fromJson(next['opponent'] as Json),
        _ => null,
      },
      super.fromJson();

  /// A server that is newer than this app may have kinds that it can't show.
  static List<TournamentSummary> listFrom(Json json) => [
    for (final one in json['tournaments'] as List)
      if (TournamentKind.read((one as Json)['kind']) != null)
        TournamentSummary.fromJson(one),
  ];

  /// How many there are.
  final int entrants;
  final int matches;
  final int played;
  final bool isOver;

  /// Empty until it is over. Several can share the first place in a table.
  final List<Entrant> winners;

  /// Whom the person can play now. Null if they have no match to play.
  final Entrant? ownOpponent;
}

/// One side of a match.
@immutable
class MatchSide {
  const MatchSide({this.entrant, this.winnerOf});

  MatchSide.fromJson(Json json)
    : entrant = json['entrant'] as int?,
      winnerOf = json['winner_of'] as int?;

  /// The place in [Tournament.entrants]. Null until it is known.
  final int? entrant;

  /// The number of the match that decides who plays here.
  final int? winnerOf;
}

@immutable
class MatchResult {
  const MatchResult({required this.winner, this.scores});

  MatchResult.fromJson(Json json)
    : winner = json['winner'] as int?,
      scores = switch (json['scores']) {
        [final int first, final int second] => (first, second),
        null => null,
        _ => throw const FormatException('Not two scores'),
      };

  /// The place in [Tournament.entrants]. Null for a draw.
  final int? winner;

  /// In the order of the sides.
  final (int, int)? scores;

  Json toJson() => {
    'winner': winner,
    'scores': switch (scores) {
      (final first, final second) => [first, second],
      null => null,
    },
  };

  @override
  bool operator ==(Object other) =>
      other is MatchResult && other.winner == winner && other.scores == scores;

  @override
  int get hashCode => Object.hash(winner, scores);
}

/// Everything about it counts from 0.
@immutable
class TournamentMatch {
  const TournamentMatch({
    required this.number,
    required this.round,
    required this.place,
    required this.sides,
    this.version = 0,
    this.isNext = false,
    this.result,
  });

  factory TournamentMatch.fromJson(Json json) => TournamentMatch(
    number: json['number'] as int,
    round: json['round'] as int,
    place: json['place'] as int,
    sides: switch (listOf(json['sides'], MatchSide.fromJson)) {
      [final first, final second] => (first, second),
      _ => throw const FormatException('Not two sides'),
    },
    version: json['version'] as int,
    isNext: json['is_next'] as bool,
    result: switch (json['result']) {
      final Json result => MatchResult.fromJson(result),
      _ => null,
    },
  );

  /// Its place in [Tournament.matches].
  final int number;
  final int round;
  final int place;
  final (MatchSide, MatchSide) sides;

  /// Goes back to the server with a result, so that nobody overwrites what they didn't see.
  final int version;

  /// Whether it can be played now.
  final bool isNext;
  final MatchResult? result;

  List<MatchSide> get bothSides => [sides.$1, sides.$2];

  /// Whether it is known who plays.
  bool get isKnown => bothSides.every((side) => side.entrant != null);

  bool has(int entrant) => bothSides.any((side) => side.entrant == entrant);
}

/// How someone does in a table.
typedef Standing = ({int place, int entrant, int won, int drawn, int lost});

/// Someone who has no match in the first round.
typedef Skip = ({int place, int entrant});

/// A whole tournament.
class Tournament extends TournamentAbout {
  const Tournament({
    required super.id,
    required super.channelId,
    required super.title,
    required super.kind,
    required super.madeBy,
    super.playersReport,
    required this.entrants,
    required this.matches,
  });

  Tournament.fromJson(super.json)
    : entrants = listOf(json['entrants'], Entrant.fromJson),
      matches = listOf(json['matches'], TournamentMatch.fromJson),
      super.fromJson() {
    _check();
  }

  /// What the screens count on, so that a strange answer is refused here.
  void _check() {
    if (matches.isEmpty || entrants.length > mostEntrants) {
      throw const FormatException('Not a tournament');
    }
    bool isEntrant(int? at) => at == null || at >= 0 && at < entrants.length;
    // The screens draw every round and place up to these.
    final bracketRounds = (entrants.length - 1).bitLength;
    bool hasPlace(int round, int place) =>
        round >= 0 &&
        place >= 0 &&
        (isBracket
            ? round < bracketRounds && place < 1 << (bracketRounds - round - 1)
            : round < mostEntrants && place < mostEntrants);
    for (final (at, match) in matches.indexed) {
      final isFine =
          match.number == at &&
          hasPlace(match.round, match.place) &&
          isEntrant(match.result?.winner) &&
          match.bothSides.every(
            (side) =>
                isEntrant(side.entrant) &&
                switch (side.winnerOf) {
                  final from? => from >= 0 && from < at,
                  null => side.entrant != null,
                },
          );
      if (!isFine) throw const FormatException('Not a tournament');
    }
  }

  final List<Entrant> entrants;

  /// The first round comes first.
  final List<TournamentMatch> matches;

  bool get isBracket => kind == TournamentKind.loserIsOut;

  int get rounds => matches.last.round + 1;
  int get played => matches.where((match) => match.result != null).length;
  bool get isOver => played == matches.length;

  List<TournamentMatch> inRound(int round) => [
    for (final match in matches)
      if (match.round == round) match,
  ];

  /// Those that can be played now.
  List<TournamentMatch> get next => [
    for (final match in matches)
      if (match.isNext && match.result == null) match,
  ];

  /// The match that the winner of [match] goes on to. Null after the final and in a table.
  TournamentMatch? after(TournamentMatch match) => matches
      .where(
        (one) => one.bothSides.any((side) => side.winnerOf == match.number),
      )
      .firstOrNull;

  bool isIn(String userId, int? entrant) =>
      entrant != null && entrants[entrant].userIds.contains(userId);

  bool plays(String userId, TournamentMatch match) =>
      match.bothSides.any((side) => isIn(userId, side.entrant));

  bool hasPlayer(String userId) =>
      entrants.any((entrant) => entrant.userIds.contains(userId));

  /// Who skips the first round, by the place that their match would have.
  List<Skip> get skips => !isBracket || rounds < 2
      ? const []
      : [
          for (final match in inRound(1))
            for (final (at, side) in match.bothSides.indexed)
              if (side.winnerOf == null)
                (place: match.place * 2 + at, entrant: side.entrant!),
        ];

  /// The table: more wins first, then more draws. Whoever has the same shares a place.
  List<Standing> get standings {
    final all = [
      for (var entrant = 0; entrant < entrants.length; entrant++)
        _standingOf(entrant),
    ];
    bool isAhead(Standing a, Standing b) =>
        a.won > b.won || a.won == b.won && a.drawn > b.drawn;
    final placed = [
      for (final one in all)
        (
          place: 1 + all.where((other) => isAhead(other, one)).length,
          entrant: one.entrant,
          won: one.won,
          drawn: one.drawn,
          lost: one.lost,
        ),
    ];
    return placed..sort(
      (a, b) => a.place != b.place ? a.place - b.place : a.entrant - b.entrant,
    );
  }

  Standing _standingOf(int entrant) {
    var (won, drawn, lost) = (0, 0, 0);
    for (final match in matches) {
      final result = match.result;
      if (result == null || !match.has(entrant)) continue;
      if (result.winner == null) {
        drawn++;
      } else if (result.winner == entrant) {
        won++;
      } else {
        lost++;
      }
    }
    return (place: 0, entrant: entrant, won: won, drawn: drawn, lost: lost);
  }

  /// Empty until it is over.
  List<int> get winners => !isOver
      ? const []
      : isBracket
      ? [?matches.last.result!.winner]
      : [
          for (final standing in standings)
            if (standing.place == 1) standing.entrant,
        ];
}
