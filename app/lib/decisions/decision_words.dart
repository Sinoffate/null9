import '../api/models.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../times/read_moments.dart';

/// The longest line about a decision that the server takes.
const longestDecision = 200;

/// Whether this person may mark messages in [channel] as decided.
bool mayDecide(Channel channel) =>
    channel.kind == ChannelKind.text && channel.may('send_messages');

/// The words of [message] on one line, or what else there is in it.
String wordsOf(Session session, Message message) {
  final words = readMoments(
    readMentions(message.words, session.usernameOf),
    isLocal: session.triesLater,
  ).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (words.isNotEmpty) return words;
  return message.files.firstOrNull?.name ?? 'A message without words';
}

/// What was decided. Null once the message is deleted and nothing else says it.
String? titleOf(Session session, Decision decision) {
  if (decision.mark.line.isNotEmpty) return decision.mark.line;
  final message = decision.message;
  return message == null ? null : wordsOf(session, message);
}

/// Such as "today" or "3 December".
String dayMarked(Decision decision) {
  final at = decision.markedAt, now = DateTime.now();
  return at.year == now.year && at.month == now.month && at.day == now.day
      ? 'today'
      : dayInWords(at, withYear: at.year != now.year);
}
