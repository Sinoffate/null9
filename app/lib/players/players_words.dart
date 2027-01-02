import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../events/event_words.dart' show dayText;
import '../screens/message_tile.dart' show timeOf;
import 'player_ask.dart';

const playersIcon = Icons.sports_esports_outlined;

/// What an ask is now.
String stateText(AskState state) => switch (state) {
  AskState.open => 'Looking for players',
  AskState.started => 'It has started',
  AskState.ended || AskState.takenBack => 'It has ended',
};

/// Such as "Today at 21:00".
String whenText(BuildContext context, DateTime time, DateTime now) =>
    '${dayText(time, now)} at ${timeOf(context, time)}';

/// The same after "at" or "for", without the day if that is today.
String _shortWhen(BuildContext context, DateTime time, DateTime now) =>
    DateUtils.isSameDay(time, now)
    ? timeOf(context, time)
    : '${dayText(time, now)}, ${timeOf(context, time)}';

/// What stands below the game. [place] is the name of the voice channel, if this person sees
/// it, and [hasPeople] says whether anyone else can still come.
String timeLine(
  BuildContext context,
  PlayerAsk ask,
  DateTime now, {
  required DateTime askedAt,
  required String askedBy,
  String? place,
}) {
  final startsAt = ask.startsAt;
  switch (ask.stateAt(now)) {
    case AskState.takenBack:
      return '$askedBy took it back';
    case AskState.ended:
      return 'It was for ${_shortWhen(context, startsAt ?? askedAt, now)}';
    case AskState.started:
      final at = _shortWhen(context, ask.startedAt ?? now, now);
      return [
        'Started at $at',
        if (place != null) 'In the voice channel $place',
      ].join('. ');
    case AskState.open when ask.needsChannel:
      return 'It is full, and needs another voice channel';
    case AskState.open when startsAt == null:
      return 'Now. It starts when it is full';
    case AskState.open when ask.isTime(now):
      return 'It is time. ${ask.people.length} of ${ask.places} are in';
    case AskState.open:
      final when = whenText(context, startsAt!, now);
      return ask.isFull
          ? '$when. The voice channel opens then'
          : '$when. It starts then if it is full';
  }
}

/// What a screen reader says about the whole card.
String askInWords(
  BuildContext context,
  Message message,
  PlayerAsk ask,
  DateTime now,
) {
  final names = [for (final one in ask.people) one.name].join(', ');
  final state = switch (ask.stateAt(now)) {
    AskState.open => '${message.authorName} looks for players',
    final other => stateText(other),
  };
  return '$state. ${ask.game}. ${ask.people.length} of ${ask.places} are in'
      '${names.isEmpty ? '' : ': $names'}';
}
