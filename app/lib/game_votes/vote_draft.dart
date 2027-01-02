import 'dart:math';

import '../random_id.dart';
import 'game_vote.dart';

/// As many games, and as many times, as one vote can have.
const mostOptions = 10;

/// A vote on a game night that someone is making.
class VoteDraft {
  /// As on the server.
  static const _longest = Duration(days: 14);

  /// The text channel that is asked.
  String? askedIn;
  List<String> games = const ['', ''];
  List<DateTime> times = const [];

  /// The voice channel for the event.
  String? channelId;

  /// Null until the person chooses one.
  DateTime? chosenEnd;

  /// Lets the server recognise the vote when it is sent again.
  String nonce = randomId();

  /// The games that have a name.
  List<String> get _named => [
    for (final game in games)
      if (game.trim().isNotEmpty) game.trim(),
  ];

  DateTime? get firstTime =>
      times.isEmpty ? null : times.reduce((a, b) => a.isBefore(b) ? a : b);

  /// What keeps the games and times from being a vote, if it isn't that something is missing.
  String? problemAt(DateTime now) => _named.toSet().length < _named.length
      ? 'Two of the games are the same.'
      : times.any((time) => !time.isAfter(now))
      ? 'One of the times has passed.'
      : null;

  /// Whether there are enough games and times.
  bool get hasEnough =>
      _named.isNotEmpty &&
      times.isNotEmpty &&
      max(_named.length, times.length) >= 2;

  /// Every end that can be chosen, the earliest first: all are before the first time.
  List<DateTime> endsAt(DateTime now) {
    final first = firstTime;
    final soonest = now.add(const Duration(minutes: 5));
    final latest = now.add(_longest);
    final quarter = DateTime(
      soonest.year,
      soonest.month,
      soonest.day,
      soonest.hour,
      (soonest.minute ~/ 15 + 1) * 15,
    );
    final hour = now.add(const Duration(minutes: 30));
    final all = {
      quarter,
      DateTime(hour.year, hour.month, hour.day, hour.hour + 1),
      for (var day = 0; day <= _longest.inDays; day++)
        DateTime(now.year, now.month, now.day + day, 18),
      ?first?.subtract(const Duration(hours: 1)),
    };
    return [
      for (final end in all)
        if (!end.isBefore(soonest) &&
            !end.isAfter(latest) &&
            (first == null || end.isBefore(first)))
          end,
    ]..sort();
  }

  /// When the vote ends: as chosen, or else tomorrow at 18:00 or as late as it can.
  DateTime? endAt(DateTime now) {
    if (chosenEnd case final end? when end.isAfter(now)) return end;
    final all = endsAt(now);
    final usual = DateTime(now.year, now.month, now.day + 1, 18);
    return all.contains(usual) ? usual : all.lastOrNull;
  }

  /// Whether a time came in before the end that the person chose.
  bool isEndTooLate(DateTime now) => switch ((endAt(now), firstTime)) {
    (final end?, final first?) => !end.isBefore(first),
    _ => false,
  };

  bool isReadyAt(DateTime now) =>
      hasEnough &&
      problemAt(now) == null &&
      endAt(now) != null &&
      !isEndTooLate(now);

  NewGameVote voteAt(DateTime now) => NewGameVote(
    games: _named,
    times: times,
    channelId: channelId!,
    endsAt: endAt(now)!,
  );
}
