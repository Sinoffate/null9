import '../api/models.dart';

/// The number of the text in `stats_terms.dart`. If the server counts more one day, that text
/// has to say so before this goes up.
const statsTerms = 1;

/// What the group did together in one month, as the server tells someone who joined in.
class GroupStats {
  const GroupStats({
    required this.month,
    required this.months,
    this.ownMinutes = 0,
    this.hours,
    this.games = const [],
    this.calls = const [],
  });

  GroupStats.fromJson(Json json)
    : month = json['month'] as String,
      months = (json['months'] as List).cast<String>(),
      ownMinutes = json['own_minutes'] as int,
      hours = json['hours'] as int?,
      games = listOf(json['games'], PlayedGame.fromJson),
      calls = listOf(json['calls'], LongCall.fromJson);

  /// Such as "2026-12".
  final String month;

  /// Those with a number for this person, and the current one. The newest first.
  final List<String> months;
  final int ownMinutes;

  /// Of everyone together, rounded to tens. 0 is under 10. Null if too few people were
  /// counted, or nobody: the server does not tell which.
  final int? hours;

  /// Those played most come first.
  final List<PlayedGame> games;

  /// The longest of all months come first.
  final List<LongCall> calls;
}

class PlayedGame {
  const PlayedGame({required this.name, required this.hours});

  PlayedGame.fromJson(Json json)
    : name = json['name'] as String,
      hours = json['hours'] as int;

  /// Any app can claim any game.
  final String name;

  /// As in [GroupStats].
  final int hours;
}

class LongCall {
  const LongCall({
    required this.channelId,
    required this.month,
    required this.minutes,
    required this.people,
  });

  LongCall.fromJson(Json json)
    : channelId = json['channel_id'] as String,
      month = json['month'] as String,
      minutes = json['minutes'] as int,
      people = (json['people'] as List).cast<String>();

  final String channelId;
  final String month;
  final int minutes;

  /// The ids of those who joined in.
  final List<String> people;
}
