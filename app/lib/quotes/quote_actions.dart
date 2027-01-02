import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../photo_wall/wall_actions.dart';
import '../screens/mentions.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import 'models.dart';

/// Whether [message] can go into the quote book, and this person may put it there.
bool maySaveQuote(Session session, Message message) {
  final channel = session.loadedChannel(message.channelId);
  final length = message.body.trim().runes.length;
  return session.showsQuotes &&
      !message.isDeleted &&
      !message.isStream &&
      message.quoteId == null &&
      message.isQuotable &&
      length > 0 &&
      length <= maxQuoteLength &&
      channel != null &&
      channel.may('send_messages') &&
      session.server?.timedOutUntil == null &&
      // Someone who left could not be told.
      (session.memberOf(message.authorId)?.isQuotable ??
          message.authorId == session.account.id);
}

/// What the menu of [message] offers for the quote book.
List<Widget> quoteRows(BuildContext context, Session session, Message message) {
  if (!session.showsQuotes) return const [];
  final quoteId = message.quoteId;
  final open = WallNavigation.quotesOf(context);
  return [
    if (maySaveQuote(session, message))
      MenuRow(
        icon: Icons.format_quote,
        text: 'Save as a quote',
        onPressed: () => unawaited(_save(context, session, message)),
      ),
    if (quoteId != null && open != null)
      MenuRow(
        icon: Icons.format_quote,
        text: 'Show in the quote book',
        onPressed: () => open(quoteId),
      ),
  ];
}

Future<void> _save(
  BuildContext context,
  Session session,
  Message message,
) async {
  final messenger = ScaffoldMessenger.of(context);
  await _attempt(messenger, () async {
    final quote = await session.api.saveQuote(message.id);
    // Someone else may have been faster.
    final isMine = quote.savedBy == session.account.id;
    _say(
      messenger,
      message.authorId == session.account.id || !isMine
          ? 'It is in the quote book now.'
          : 'It is in the quote book now. '
                '${session.nameOf(message.authorId)} is told.',
      undo: isMine
          ? () => session.quoteBook.remove(quote.serverId, quote.id)
          : null,
    );
  });
}

/// Says what came of typing a quote, with a way to take it back.
void sayTyped(
  ScaffoldMessengerState messenger,
  Session session,
  String serverId,
  TypedQuote typed, {
  required String name,
}) => _say(
  messenger,
  typed.questionId == null
      ? 'It is in the quote book now.'
      : '$name is asked first. It is in the book once they say yes.',
  undo: () => session.quoteBook.remove(serverId, typed.id),
);

/// What the menu of [quote] offers.
List<Widget> quoteMenu(
  BuildContext context,
  Session session,
  Quote quote, {
  required void Function(Message message) onShowMessage,
}) {
  final isMe = quote.userId == session.account.id;
  final channelId = quote.channelId;
  final mayManage = channelId == null
      ? session.server?.permissions.contains('manage_messages') ?? false
      : session.loadedChannel(channelId)?.may('manage_messages') ?? false;
  return menuGroups([
    [
      if (quote.messageId case final messageId?)
        MenuRow(
          icon: Icons.chat_bubble_outline,
          text: 'Show message',
          onPressed: () => unawaited(
            showMessageOf(
              ScaffoldMessenger.of(context),
              session,
              messageId,
              onShowMessage,
            ),
          ),
        ),
      MenuRow(
        icon: Icons.copy_outlined,
        text: 'Copy text',
        onPressed: () => Clipboard.setData(
          ClipboardData(text: readMentions(quote.body, session.usernameOf)),
        ),
      ),
    ],
    [
      if (isMe)
        MenuRow(
          icon: Icons.delete_outline,
          text: quote.messageId == null
              ? 'Take it out…'
              : 'Take it out for good…',
          isHarmful: true,
          onPressed: () => unawaited(
            takeOutQuote(
              context,
              session,
              quote.serverId,
              quote.id,
              isTyped: quote.messageId == null,
            ),
          ),
        )
      else if (quote.savedBy == session.account.id || mayManage)
        MenuRow(
          icon: Icons.delete_outline,
          text: 'Remove from the book',
          isHarmful: true,
          onPressed: () {
            final messenger = ScaffoldMessenger.of(context);
            unawaited(
              _attempt(messenger, () async {
                await session.quoteBook.remove(quote.serverId, quote.id);
                _say(messenger, 'It is out of the book.');
              }),
            );
          },
        ),
    ],
  ]);
}

/// Opens the message that a quote is from.
Future<void> showMessageOf(
  ScaffoldMessengerState messenger,
  Session session,
  String messageId,
  void Function(Message message) onShowMessage,
) => _attempt(messenger, () async {
  onShowMessage(await session.api.message(messageId));
});

/// Asks someone whether to take a quote of theirs out of the book, and does it.
Future<void> takeOutQuote(
  BuildContext context,
  Session session,
  String serverId,
  String id, {
  required bool isTyped,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(isTyped ? 'Take it out?' : 'Take it out for good?'),
      content: SizedBox(
        width: 420,
        child: Text(
          isTyped
              ? 'It goes away for everyone. Others can ask you about it again. '
                    'To stop that, turn off "Others may quote me" in the '
                    'settings, under "Account".'
              : 'It goes away for everyone. This message can never be saved as '
                    'a quote again.',
          style: const TextStyle(fontSize: 16),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep it'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Take it out'),
        ),
      ],
    ),
  );
  if (isSure != true) return;
  await _attempt(messenger, () async {
    await session.quoteBook.remove(serverId, id);
    _say(messenger, 'It is out of the book.');
  });
}

Future<void> _attempt(
  ScaffoldMessengerState messenger,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on ApiException catch (error) {
    _say(messenger, error.message);
  }
}

void _say(
  ScaffoldMessengerState messenger,
  String text, {
  Future<void> Function()? undo,
}) {
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        // The server waits as long before it tells the person quoted.
        duration: undo == null
            ? const Duration(seconds: 4)
            : const Duration(seconds: 10),
        persist: false,
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(_attempt(messenger, undo)),
              ),
      ),
    );
}
