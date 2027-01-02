import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../message_body/message_body.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'quote_actions.dart';

/// Such as "Today. From raids" or "24 December. Typed by Vee".
String quoteOrigin(Session session, Quote quote) {
  final now = DateTime.now();
  final day = quote.saidAt;
  final when = DateUtils.isSameDay(day, now)
      ? 'Today'
      : dayInWords(day, withYear: day.year != now.year);
  final channelId = quote.channelId;
  if (channelId == null) {
    final isMe = quote.savedBy == session.account.id;
    return '$when. Typed by ${isMe ? 'you' : quote.savedByName}';
  }
  final channel = session.loadedChannel(channelId)?.name;
  return channel == null ? when : '$when. From $channel';
}

/// The words of a quote, formatted like a message.
class QuoteWords extends StatelessWidget {
  const QuoteWords({
    super.key,
    required this.session,
    required this.quote,
    this.scale = 1,
    this.hasMarks = true,
  });

  final Session session;
  final Quote quote;

  /// How large they are, compared with a message.
  final double scale;

  /// Whether there are quotation marks around them.
  final bool hasMarks;

  @override
  Widget build(BuildContext context) {
    final known = session.emojiOf(quote.serverId);
    final words = MessageBody(
      text: hasMarks ? '“${quote.body}”' : quote.body,
      mentionName: session.nameOf,
      emoji: known == null
          ? null
          : {
              for (final MapEntry(key: name, value: id) in quote.emoji.entries)
                name: ?known.byId[id],
            },
    );
    return scale == 1
        ? words
        : MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                MediaQuery.textScalerOf(context).scale(16) / 16 * scale,
              ),
            ),
            child: words,
          );
  }
}

/// Who said a quote, when, and where it is from.
class QuoteSpeaker extends StatelessWidget {
  const QuoteSpeaker({
    super.key,
    required this.session,
    required this.quote,
    this.size = 24,
  });

  final Session session;
  final Quote quote;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isMe = quote.userId == session.account.id;
    return Row(
      spacing: 10,
      children: [
        PersonPicture(id: quote.userId, name: quote.userName, size: size),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMe ? '${quote.userName} (you)' : quote.userName,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: palette.roleOnMain(
                    session.colourRoleOf(quote.userId)?.color,
                  ),
                ),
              ),
              Text(
                quoteOrigin(session, quote),
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One quote of the book.
class QuoteCard extends StatelessWidget {
  const QuoteCard({
    super.key,
    required this.session,
    required this.quote,
    required this.onShowMessage,
    this.isMarked = false,
  });

  final Session session;
  final Quote quote;
  final void Function(Message message) onShowMessage;

  /// Whether the person came here to see this one.
  final bool isMarked;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 14),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: isMarked ? palette.accent : palette.panel),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    QuoteWords(session: session, quote: quote),
                    QuoteSpeaker(session: session, quote: quote),
                  ],
                ),
              ),
            ),
            MenuAnchor(
              menuChildren: quoteMenu(
                context,
                session,
                quote,
                onShowMessage: onShowMessage,
              ),
              builder: (context, menu, _) => IconButton(
                tooltip: 'Quote options',
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
