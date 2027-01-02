import 'package:material_ui/material_ui.dart';

import '../events/event_words.dart';
import '../screens/message_tile.dart' show timeOf;
import 'game_vote.dart';

/// Such as "Tomorrow, 20:00" or "Fri, 8 January, 20:00".
String voteTimeText(BuildContext context, DateTime time, DateTime now) =>
    '${dayText(time, now)}, ${timeOf(context, time)}';

/// The same in the middle of a sentence.
String voteTimeInText(BuildContext context, DateTime time, DateTime now) {
  final day = dayText(time, now);
  final isNear = day == 'Today' || day == 'Tomorrow';
  return '${isNear ? day.toLowerCase() : day}, ${timeOf(context, time)}';
}

/// What a vote asks. A game that everyone knows already is the title by itself.
String voteTitle(GameVote vote) => switch (vote) {
  GameVote(games: [final only]) => only.name,
  GameVote(times: [_]) => 'What do we play?',
  _ => 'What do we play, and when?',
};

/// Such as "Two" for the start of a sentence, up to ten.
String countWord(int count) => const [
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
][count - 2];

/// Such as "Valheim, Rust and Lethal Company".
String allNames(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} and ${names.last}';
