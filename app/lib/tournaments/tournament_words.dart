import 'models.dart';

/// How many skip the first round of a bracket. They are the first in the list.
int skippedBy(int entrants) {
  var places = 2;
  while (places < entrants) {
    places *= 2;
  }
  return places - entrants;
}

/// What the order of the list does in a bracket.
String whoSkips(int entrants) {
  if (entrants == 2) return 'The two play the final.';
  const meet = 'The first two can only meet in the final.';
  return switch (skippedBy(entrants)) {
    0 => meet,
    1 => 'With $entrants, the first in the list skips a round. $meet',
    final many =>
      'With $entrants, the first $many in the list skip a round. $meet',
  };
}

String inOneLine(List<String> names) => switch (names) {
  [] => '',
  [final one] => one,
  [...final first, final last] => '${first.join(', ')} and $last',
};

/// The name of an entrant.
String entrantName(Entrant entrant, String Function(String userId) nameOf) =>
    entrant.name ??
    (entrant.userIds.isEmpty
        ? 'Someone who left'
        : inOneLine([for (final id in entrant.userIds) nameOf(id)]));

/// What the app says about a tournament.
class TournamentWords {
  const TournamentWords(this.of, {required this.ownId, required this._nameOf});

  final Tournament of;
  final String ownId;
  final String Function(String userId) _nameOf;

  String person(String userId) => _nameOf(userId);

  String name(int entrant) => entrantName(of.entrants[entrant], _nameOf);

  String nameOrYou(int entrant) {
    if (!of.isIn(ownId, entrant)) return name(entrant);
    return of.entrants[entrant].name == null
        ? '${name(entrant)} (you)'
        : '${name(entrant)} (your team)';
  }

  bool get hasTeams =>
      of.entrants.any((one) => one.userIds.length > (one.name == null ? 1 : 0));

  String get howMany =>
      '${of.entrants.length} ${hasTeams ? 'teams' : 'people'}';

  String get how =>
      of.isBracket ? 'The loser is out' : 'Everyone plays everyone';

  int _roundsAfter(int round) => of.rounds - 1 - round;

  /// The name of a round of a bracket.
  String round(int round) => switch (_roundsAfter(round)) {
    0 => 'Final',
    1 => 'Semifinals',
    2 => 'Quarterfinals',
    3 => 'Round of 16',
    _ => 'First round',
  };

  /// The same for a small button.
  String shortRound(int round) => switch (_roundsAfter(round)) {
    0 => 'Final',
    1 => 'Semi',
    2 => 'Quarter',
    3 => 'Of 16',
    _ => 'First',
  };

  String _oneOf(int round) => switch (_roundsAfter(round)) {
    0 => 'Final',
    1 => 'Semifinal',
    2 => 'Quarterfinal',
    3 => 'Match of the round of 16',
    _ => 'Match of the first round',
  };

  (int, int) _countOf(TournamentMatch match) {
    final all = of.inRound(match.round);
    return (all.indexOf(match) + 1, all.length);
  }

  /// Such as "Semifinal 1 of 2".
  String match(TournamentMatch match) {
    if (!of.isBracket) {
      return 'Match ${match.number + 1} of ${of.matches.length}';
    }
    final (at, all) = _countOf(match);
    final one = _oneOf(match.round);
    return all == 1 ? one : '$one $at of $all';
  }

  /// Who plays there, or who will.
  String side(MatchSide side) {
    if (side.entrant case final entrant?) return nameOrYou(entrant);
    final from = of.matches[side.winnerOf!];
    if (from.isKnown) {
      return 'Winner of ${inOneLine([for (final one in from.bothSides) name(one.entrant!)])}';
    }
    final one = _oneOf(from.round);
    return 'Winner of ${one[0].toLowerCase()}${one.substring(1)} ${_countOf(from).$1}';
  }

  String _plain(MatchSide side) => switch (side.entrant) {
    final entrant? => name(entrant),
    null => this.side(side),
  };

  /// Such as "Ann against Vee".
  String pair(TournamentMatch match) =>
      '${_plain(match.sides.$1)} against ${_plain(match.sides.$2)}';

  /// The match that the person can play now, the first one in a table.
  TournamentMatch? get ownNext =>
      of.next.where((match) => of.plays(ownId, match)).firstOrNull;

  /// The other side of a match that the person plays in.
  String opponentIn(TournamentMatch match) => name(
    match.bothSides
        .map((side) => side.entrant!)
        .firstWhere(
          (entrant) => !of.isIn(ownId, entrant),
          orElse: () => match.sides.$2.entrant!,
        ),
  );

  /// The most important thing about it at this moment.
  String get now {
    if (of.isOver) {
      final winners = of.winners;
      if (winners case [final winner]) {
        if (!of.isIn(ownId, winner)) return '${name(winner)} won';
        return of.entrants[winner].name == null ? 'You won' : 'Your team won';
      }
      final names = inOneLine([for (final winner in winners) name(winner)]);
      return '$names share the first place';
    }
    if (ownNext case final match?) return 'You play ${opponentIn(match)} now';
    const most = 2;
    final next = of.next;
    final more = next.length - most;
    final names = [for (final match in next.take(most)) pair(match)].join(', ');
    return more > 0 ? 'Next: $names and $more more' : 'Next: $names';
  }

  /// What comes after the person's own match. Null if there is nothing to say.
  String? get then {
    final match = of.isBracket ? ownNext : null;
    if (match == null) return null;
    final after = of.after(match);
    if (after == null) return 'Whoever wins this wins the tournament.';
    final other = after.bothSides.firstWhere(
      (side) => side.winnerOf != match.number,
    );
    if (other.entrant case final entrant?) {
      return 'Whoever wins meets ${name(entrant)}.';
    }
    if (_roundsAfter(match.round) == 1) {
      return 'Whoever wins meets the winner of the other semifinal.';
    }
    final waited = side(other);
    return 'Whoever wins meets the ${waited[0].toLowerCase()}${waited.substring(1)}.';
  }

  /// Such as "Vee won, 2 to 1". The match has a result.
  String result(TournamentMatch match) {
    final MatchResult(:winner, :scores) = match.result!;
    final said = winner == null ? 'A draw' : '${name(winner)} won';
    if (scores == null) return said;
    final (first, second) = scores;
    return winner != null && winner == match.sides.$2.entrant
        ? '$said, $second to $first'
        : '$said, $first to $second';
  }
}
