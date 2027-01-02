import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../giveaways/won_key.dart';
import '../files/file_list.dart';
import '../files/line_link.dart';
import '../message_body/message_body.dart';
import '../message_body/message_copying.dart';
import '../reactions/reaction_dialogs.dart';
import '../reactions/reaction_row.dart';
import '../reports/report_window.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart';
import '../screens/parts.dart';
import '../screens/timeline_view.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// The start of the message that another one answers.
class Quote extends StatelessWidget {
  const Quote(this.text, {super.key, this.onPressed});

  final String text;

  /// Null if there is nothing to show.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = StreamerScope.safeText(context, this.text);
    return SelectionContainer.disabled(
      child: Semantics(
        button: onPressed != null,
        label: 'Answers $text',
        excludeSemantics: true,
        onTap: onPressed,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(Icons.reply, size: 16, color: palette.muted),
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A quiet line between the messages.
class ChatLine extends StatelessWidget {
  const ChatLine({
    super.key,
    required this.icon,
    required this.text,
    this.button,
    this.onPressed,
    this.colour,
  });

  final IconData icon;
  final String text;

  /// What the button at the end is called. Without one, the whole line can be pressed.
  final String? button;
  final VoidCallback? onPressed;

  /// Null for the usual one.
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final colour = this.colour ?? context.palette.muted;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        spacing: 10,
        children: [
          Icon(icon, size: 18, color: colour),
          Flexible(
            child: Text(text, style: TextStyle(fontSize: 14, color: colour)),
          ),
          if (button case final button?)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: TextStyle(
                  fontFamily: context.palette.buttonFont,
                  fontSize: 14,
                ),
              ),
              onPressed: onPressed,
              child: Text(button),
            ),
        ],
      ),
    );
    return button != null || onPressed == null
        ? row
        : Semantics(
            button: true,
            child: InkWell(
              borderRadius: context.palette.corners,
              onTap: onPressed,
              child: row,
            ),
          );
  }
}

/// Something that happened, or that is missing.
class ChatNews extends StatelessWidget {
  const ChatNews({
    super.key,
    required this.session,
    required this.chat,
    required this.news,
    required this.onDetails,
  });

  final Session session;
  final DirectChat chat;
  final DirectNews news;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = newsText(
      news,
      (id) => id == session.account.id ? 'you' : session.nameInChat(chat, id),
    );
    return switch (news.kind) {
      DirectNewsKind.deviceConfirmed || DirectNewsKind.startedOver => ChatLine(
        icon: Icons.shield_outlined,
        text: text,
        button: 'Look closer',
        onPressed: onDetails,
      ),
      DirectNewsKind.missing => ChatLine(
        icon: Icons.warning_amber_rounded,
        colour: palette.warning,
        text: text,
        onPressed: () => unawaited(_explain(context)),
      ),
      DirectNewsKind.gap => ChatLine(
        icon: Icons.warning_amber_rounded,
        colour: palette.warning,
        text: _gap(context),
      ),
      DirectNewsKind.noOlder => const DirectCard(
        icon: Icons.info_outline,
        title: 'Older messages are not here',
        text:
            'This device reads what was written since it was added. Your other '
            'devices still have the rest. The server can\'t give it back.',
        isRead: false,
      ),
      final kind => ChatLine(
        icon: switch (kind) {
          DirectNewsKind.added => Icons.add,
          DirectNewsKind.takenOut => Icons.person_remove_outlined,
          DirectNewsKind.left => Icons.logout,
          DirectNewsKind.renamed => Icons.edit_outlined,
          DirectNewsKind.runsGroup => Icons.person_outline,
          DirectNewsKind.newerApp => Icons.system_update_outlined,
          _ => Icons.info_outline,
        },
        text: text,
      ),
    };
  }

  /// With the days too, if it was not all on one.
  String _gap(BuildContext context) {
    final from = news.at;
    final until = news.until ?? from;
    final isOneDay = DateUtils.isSameDay(from, until);
    String say(DateTime time) =>
        [if (!isOneDay) '${dayInWords(time)}, ', timeOf(context, time)].join();
    return "Messages from ${say(from)} to ${say(until)} can't be read on this "
        'device';
  }

  Future<void> _explain(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('A message may be missing'),
      content: const SizedBox(
        width: 420,
        child: Text(
          'Each device counts its messages, and one number is not here. The '
          'server or the connection may have held it back. Ask them to send it '
          'again.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// One message, with what can be done to it.
class ChatMessage extends StatefulWidget {
  const ChatMessage({
    super.key,
    required this.session,
    required this.chat,
    required this.message,
    required this.follows,
    required this.answered,
    required this.mayWrite,
    required this.isRequest,
    required this.onReply,
  });

  final Session session;
  final DirectChat chat;
  final DirectMessage message;

  /// Whether it goes under the picture and name of the message above.
  final bool follows;

  /// The message that it answers.
  final Quote? answered;

  /// Whether the person can answer and react.
  final bool mayWrite;

  /// Whether it is from someone whom the person has not accepted. Nothing in it opens then.
  final bool isRequest;
  final VoidCallback onReply;

  @override
  State<ChatMessage> createState() => _ChatMessageState();
}

class _ChatMessageState extends State<ChatMessage> {
  final _menuFocus = FocusNode();
  bool _isPointedAt = false;

  DirectMessage get _message => widget.message;
  DirectChat get _chat => widget.chat;

  @override
  void initState() {
    super.initState();
    _menuFocus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  /// The emoji of a server mean nothing here, so there is never a [customId].
  void _react(String emoji, {required bool reacted, String? customId}) =>
      unawaited(
        tryDirect(
          context,
          () => _chat.react(_message, emoji, reacted: reacted),
        ),
      );

  Future<void> _addReaction() async {
    final chosen = await chooseEmoji(context);
    if (chosen != null && mounted) _react(chosen.emoji, reacted: true);
  }

  void _showReactions() => unawaited(
    showKnownReactions(
      context,
      _message.reactions,
      ownId: widget.session.account.id,
    ),
  );

  Future<void> _edit() => showDialog<void>(
    context: context,
    builder: (_) => EditDialog(
      session: widget.session,
      channelId: null,
      text: _message.body,
      mayBeEmpty: _message.files.isNotEmpty,
      onSave: (text) async {
        if (text != _message.body) await _chat.edit(_message, text);
      },
    ),
  );

  Future<void> _delete() => askThenDo(
    context,
    widget.session,
    title: 'Delete this message?',
    cancel: 'Keep it',
    action: 'Delete',
    onAction: () => _chat.delete(_message),
    children: const [
      Text(
        'It goes away on every device that gets the request. Someone may have '
        'kept a copy.',
        style: TextStyle(fontSize: 16, height: 1.5),
      ),
    ],
  );

  Widget _menu(bool isMine) {
    final person = _chat.others
        .where((one) => one.id == _message.authorId)
        .firstOrNull;
    final items = menuGroups([
      [
        if (widget.mayWrite) ...[
          MenuRow(icon: Icons.reply, text: 'Reply', onPressed: widget.onReply),
          MenuRow(
            icon: Icons.add_reaction_outlined,
            text: 'Add a reaction',
            onPressed: () => unawaited(_addReaction()),
          ),
        ],
        if (_message.reactions.isNotEmpty)
          MenuRow(
            icon: Icons.emoji_emotions_outlined,
            text: 'See who reacted',
            onPressed: _showReactions,
          ),
      ],
      [
        if (_message.body.isNotEmpty)
          MenuRow(
            icon: Icons.copy_outlined,
            text: 'Copy text',
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: _message.body)),
          ),
        if (isMine &&
            widget.mayWrite &&
            _message.voiceLength == null &&
            _message.gift == null)
          MenuRow(icon: Icons.edit_outlined, text: 'Edit', onPressed: _edit),
      ],
      if (_chat.isGroup && person != null && !widget.isRequest)
        directActions(
          context,
          widget.session,
          person.id,
          person.name,
          username: person.username,
        ),
      [
        if (person != null && widget.session.mayReport(person.id))
          reportRow(
            () => unawaited(
              showReportWindow(
                context,
                widget.session,
                ReportedPrivate(_chat, person, message: _message),
              ),
            ),
          ),
        if (isMine)
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete',
            onPressed: _delete,
            isHarmful: true,
          ),
      ],
    ]);
    if (items.isEmpty) return const SizedBox(width: 40);
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    // Nothing hovers over a touch screen.
    final isShown = _isPointedAt || _menuFocus.hasFocus || isTouch;
    return MenuAnchor(
      childFocusNode: _menuFocus,
      menuChildren: items,
      builder: (context, menu, _) => Opacity(
        opacity: isShown || menu.isOpen ? 1 : 0,
        alwaysIncludeSemantics: true,
        child: IconButton(
          focusNode: _menuFocus,
          tooltip: 'Message options',
          color: context.palette.muted,
          style: isTouch ? null : flatIconButton,
          icon: const Icon(Icons.more_horiz),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final message = _message;
    final isMine = message.authorId == session.account.id;
    final detail = [
      if (message.isEdited) 'edited',
      if (message.saidAt case final said?)
        'Their clock said ${dayInWords(said.toLocal())}, '
            '${timeOf(context, said.toLocal())}',
    ].join('. ');
    return MouseRegion(
      onEnter: (_) => setState(() => _isPointedAt = true),
      onExit: (_) => setState(() => _isPointedAt = false),
      child: CopiedLines(
        child: MessageFrame(
          authorId: message.authorId,
          name: session.nameInChat(_chat, message.authorId),
          time: message.at,
          detail: detail.isEmpty ? null : detail,
          follows: widget.follows,
          trailing: _menu(isMine),
          children: [
            ?widget.answered,
            if (message.gift case final gift?)
              WonKey(
                gift: gift,
                from: session.nameInChat(_chat, message.authorId),
                to: isMine ? _chat.others.firstOrNull?.name : null,
              )
            else if (widget.isRequest) ...[
              // Plain, so that no link in it opens.
              if (message.body.isNotEmpty)
                ReadableWidth(
                  child: Text(
                    message.body,
                    style: const TextStyle(fontSize: 16, height: 1.5),
                  ),
                ),
              if (message.files.isNotEmpty)
                Text(
                  'You can open files once you accept.',
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
            ] else ...[
              if (message.body.isNotEmpty)
                ReadableWidth(
                  child: MessageBody(
                    text: message.body,
                    mentionName: (id) => session.nameInChat(_chat, id),
                  ),
                ),
              if (message.files.isNotEmpty)
                if (session.direct case final direct?)
                  FileList(
                    api: direct,
                    files: message.files,
                    linkTo: (file, line) => LineLink(
                      server: session.address.authority,
                      // The server gave it one before it had any message.
                      chatId: _chat.id!,
                      messageId: message.id,
                      fileId: file.id,
                      line: line,
                    ),
                  ),
            ],
            if (message.reactions.isNotEmpty)
              ReactionRow(
                reactions: message.reactions,
                ownId: session.account.id,
                mayReact: widget.mayWrite,
                onReact: _react,
                onAdd: () => unawaited(_addReaction()),
                onShowPeople: _showReactions,
              ),
          ],
        ),
      ),
    );
  }
}

/// A message of this person that the server does not have yet.
class ChatOutgoing extends StatelessWidget {
  const ChatOutgoing({
    super.key,
    required this.session,
    required this.chat,
    required this.message,
    required this.follows,
    required this.answered,
  });

  final Session session;
  final DirectChat chat;
  final DirectOutgoing message;
  final bool follows;
  final Quote? answered;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    void delete() => chat.discard(message);
    return CopiedLines(
      child: MessageFrame(
        authorId: session.account.id,
        name: session.account.displayName,
        time: message.createdAt,
        follows: follows,
        children: [
          ?answered,
          if (message.gift case final gift?)
            WonKey(
              gift: gift,
              from: session.account.displayName,
              to: chat.others.firstOrNull?.name,
            )
          else if (message.body.isNotEmpty)
            ReadableWidth(
              child: MessageBody(
                text: message.body,
                mentionName: (id) => session.nameInChat(chat, id),
              ),
            ),
          for (final file in message.files)
            Text('${file.name}, ${sizeText(file.size)}'),
          switch (message.state) {
            OutgoingState.sending => Row(
              spacing: 8,
              children: [
                Text(switch (message.progress) {
                  final progress? => 'Sending… ${(progress * 100).floor()}%',
                  null => 'Sending…',
                }, style: small),
                if (message.progress != null)
                  TextButton(onPressed: delete, child: const Text('Cancel')),
              ],
            ),
            OutgoingState.waiting => Row(
              spacing: 8,
              children: [
                Text('Waiting', style: small),
                TextButton(onPressed: delete, child: const Text('Delete')),
              ],
            ),
            final state => Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: palette.danger,
                ),
                const Problem('Not sent'),
                if (state == OutgoingState.failed)
                  TextButton(
                    onPressed: () => chat.retry(message),
                    child: const Text('Try again'),
                  ),
                TextButton(onPressed: delete, child: const Text('Delete')),
              ],
            ),
          },
        ],
      ),
    );
  }
}
