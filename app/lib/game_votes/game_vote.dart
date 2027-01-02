import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What one person chooses in a vote, by the places in its games and times.
typedef VoteChoice = ({Set<int> games, Set<int> times});

/// Takes a vote back.
const VoteChoice noChoice = (games: {}, times: {});

/// Something that people can choose: a game or a time.
@immutable
sealed class VoteOption {
  const VoteOption({this.votes = 0, this.mine = false, this.people = const []});

  VoteOption._(Json json)
    : votes = json['votes'] as int,
      mine = json['mine'] as bool,
      people = listOf(
        json['people'],
        (person) =>
            (id: person['user_id'] as String, name: person['name'] as String),
      );

  final int votes;

  /// Whether this person chose it.
  final bool mine;

  /// Those who chose it first, or everyone when asked for that.
  final List<({String id, String name})> people;

  int _votesWith({required bool mine}) =>
      votes + (mine ? 1 : 0) - (this.mine ? 1 : 0);
}

class VotedGame extends VoteOption {
  const VotedGame(this.name, {super.votes, super.mine, super.people});

  VotedGame.fromJson(super.json) : name = json['name'] as String, super._();

  /// As typed by whoever made the vote, so never trusted.
  final String name;

  VotedGame _chosen(bool mine) => VotedGame(
    name,
    votes: _votesWith(mine: mine),
    mine: mine,
    people: people,
  );
}

class VotedTime extends VoteOption {
  const VotedTime(this.startsAt, {super.votes, super.mine, super.people});

  VotedTime.fromJson(super.json)
    : startsAt = _time(json['starts_at']),
      super._();

  /// On this device's clock.
  final DateTime startsAt;

  VotedTime _chosen(bool mine) => VotedTime(
    startsAt,
    votes: _votesWith(mine: mine),
    mine: mine,
    people: people,
  );
}

enum VoteState {
  open('open'),

  /// For a few seconds, until the server has counted.
  ended('ended'),

  /// Whoever made the vote decides.
  tie('tie'),
  won('won'),
  noEvent('no_event');

  const VoteState(this.name);

  /// What the server calls it.
  final String name;
}

/// Why there is no event.
enum NoEventReason {
  noVotes('no_votes'),
  tooLate('too_late'),
  cannotPlan('cannot_plan');

  const NoEventReason(this.name);

  /// What the server calls it.
  final String name;
}

/// The places of those with the most votes, when that is more than one.
@immutable
class VoteTie {
  const VoteTie({
    required this.games,
    required this.times,
    required this.until,
  });

  VoteTie.fromJson(Json json)
    : games = (json['games'] as List).cast(),
      times = (json['times'] as List).cast(),
      until = _time(json['until']);

  /// Only one where there is nothing to decide.
  final List<int> games, times;

  /// Without a decision by then, there is no event.
  final DateTime until;
}

/// A vote on what to play and when. What wins becomes an event.
@immutable
class GameVote {
  const GameVote({
    required this.games,
    required this.times,
    required this.endsAt,
    this.state = VoteState.open,
    this.reason,
    this.voters = 0,
    this.tie,
    this.game,
    this.time,
    this.channelId,
    this.eventId,
  });

  GameVote.fromJson(Json json)
    : games = listOf(json['games'], VotedGame.fromJson),
      times = listOf(json['times'], VotedTime.fromJson),
      endsAt = _time(json['ends_at']),
      // Of a newer server, it is at least over.
      state = VoteState.values.firstWhere(
        (one) => one.name == json['state'],
        orElse: () => VoteState.ended,
      ),
      reason = NoEventReason.values
          .where((one) => one.name == json['reason'])
          .firstOrNull,
      voters = json['voters'] as int,
      tie = switch (json['tie']) {
        final Json tie => VoteTie.fromJson(tie),
        _ => null,
      },
      game = json['game'] as int?,
      time = json['time'] as int?,
      channelId = json['channel_id'] as String?,
      eventId = json['event_id'] as String?;

  final List<VotedGame> games;
  final List<VotedTime> times;
  final DateTime endsAt;
  final VoteState state;
  final NoEventReason? reason;

  /// How many people voted.
  final int voters;
  final VoteTie? tie;

  /// The places of what won.
  final int? game, time;

  /// The voice channel. Null for whoever can't see it, and once the event is gone.
  final String? channelId;

  /// The same for the event that came from the vote.
  final String? eventId;

  bool isOver(DateTime now) => state != VoteState.open || !now.isBefore(endsAt);

  static Set<int> _mine(List<VoteOption> options) => {
    for (final (at, option) in options.indexed)
      if (option.mine) at,
  };

  /// What this person chose.
  VoteChoice get mine => (games: _mine(games), times: _mine(times));

  static bool _isVote(VoteChoice choice) =>
      choice.games.isNotEmpty || choice.times.isNotEmpty;

  /// The same vote once this person has chosen [choice] and nothing else.
  GameVote choosing(VoteChoice choice) => GameVote(
    games: [
      for (final (at, game) in games.indexed)
        game._chosen(choice.games.contains(at)),
    ],
    times: [
      for (final (at, time) in times.indexed)
        time._chosen(choice.times.contains(at)),
    ],
    endsAt: endsAt,
    state: state,
    reason: reason,
    voters: voters + (_isVote(choice) ? 1 : 0) - (_isVote(mine) ? 1 : 0),
    tie: tie,
    game: game,
    time: time,
    channelId: channelId,
    eventId: eventId,
  );
}

/// A vote that goes with a new message.
@immutable
class NewGameVote {
  const NewGameVote({
    required this.games,
    required this.times,
    required this.channelId,
    required this.endsAt,
  });

  final List<String> games;
  final List<DateTime> times;

  /// The voice channel for the event.
  final String channelId;
  final DateTime endsAt;

  Json toJson() => {
    'games': games,
    'times': [for (final time in times) time.toUtc().toIso8601String()],
    'channel_id': channelId,
    'ends_at': endsAt.toUtc().toIso8601String(),
  };
}

DateTime _time(Object? json) => DateTime.parse(json! as String).toLocal();
