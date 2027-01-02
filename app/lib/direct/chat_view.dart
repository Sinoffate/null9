import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/attach_files.dart';
import '../files/outgoing_file.dart';
import '../gifs/gif_picture.dart';
import '../screens/page_header.dart';
import '../screens/parts.dart';
import '../screens/timeline_view.dart';
import '../state/session.dart';
import '../stickers/sticker_view.dart';
import '../theme/palette.dart';
import '../voice_messages/record_voice.dart';
import 'ask_to_connect.dart';
import 'chat_details.dart';
import 'chat_files.dart';
import 'chat_holds.dart';
import 'chat_messages.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// What is beside a conversation, or in its place on a phone.
enum ChatSide { none, details, files }

/// A private conversation, with who can read it beside it or in its place.
class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.session,
    required this.chat,
    this.target,
    required this.side,
    required this.onSide,
    this.onBack,
    required this.onGone,
  });

  final Session session;
  final DirectChat chat;

  /// The id of a message to show, in place of the newest one.
  final String? target;
  final ChatSide side;
  final void Function(ChatSide side) onSide;

  /// Null on a computer.
  final VoidCallback? onBack;

  /// The conversation is not there any more.
  final VoidCallback onGone;

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _messages = GlobalKey<ChatMessagesState>();
  late final _text = TextEditingController(text: _chat.draft);
  final _writing = FocusNode();
  final _box = GlobalKey();

  /// Whatever stands in place of the message box.
  final _held = FocusNode(skipTraversal: true, canRequestFocus: false);
  DirectMessage? _replyTo;
  late DirectHold? _holdBefore = _chat.hold;

  DirectChat get _chat => widget.chat;
  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => _chat.draft = _text.text);
    _chat.addListener(_onChange);
    // Not while the screen is being built, because it can change at once.
    scheduleMicrotask(() => unawaited(_chat.open()));
  }

  @override
  void dispose() {
    _chat.removeListener(_onChange);
    _text.dispose();
    _writing.dispose();
    _held.dispose();
    super.dispose();
  }

  void _onChange() {
    final before = _holdBefore;
    final now = _holdBefore = _chat.hold;
    if (before is! HoldNewDevice && before is! HoldReturned ||
        now != null ||
        !mounted) {
      return;
    }
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        'You can write to ${nameOfChat(_chat)} now',
        TextDirection.ltr,
      ),
    );
    // Only from the warning, so that no key goes into the box that was meant for elsewhere.
    if (_held.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _writing.requestFocus(),
      );
    }
  }

  void _send() {
    final text = _text.text.trim();
    final files = _chat.draftFiles.value;
    if (text.isEmpty && files.isEmpty ||
        files.length > filesPerMessage ||
        tooLong(text) > 0) {
      return;
    }
    _text.clear();
    _chat.draftFiles.value = const [];
    final replyTo = _replyTo?.id;
    setState(() => _replyTo = null);
    _chat.send(text, replyTo: replyTo, files: files);
    _messages.currentState?.toNewest();
    _writing.requestFocus();
  }

  void _sendGif(ServerGif gif) => _sendAlone(gifToSend(_session.api, gif));

  void _sendSticker(OutgoingFile sticker) {
    final files = _chat.draftFiles;
    if (Composer.isStarted(_text, files)) {
      files.value = [...files.value, sticker];
    } else {
      _sendAlone(sticker);
    }
  }

  /// At once, whatever is in the box.
  void _sendAlone(OutgoingFile file) {
    final replyTo = _replyTo?.id;
    setState(() => _replyTo = null);
    _chat.send('', replyTo: replyTo, files: [file]);
    _messages.currentState?.toNewest();
  }

  void _reply(DirectMessage message) {
    setState(() => _replyTo = message);
    _writing.requestFocus();
  }

  void _openDetails() => widget.onSide(ChatSide.details);

  Widget _composer(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      if (_replyTo case final message?)
        Row(
          children: [
            Expanded(
              child: Text(
                'Replying to '
                '${message.authorId == _session.account.id ? 'yourself' : _session.nameInChat(_chat, message.authorId)}',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
            ),
            IconButton(
              tooltip: "Don't reply to it",
              onPressed: () => setState(() => _replyTo = null),
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
      VoiceBar(
        place: _chat.voiceDraft,
        whoCanListen: _chat.isGroup
            ? 'Only the people in this group can listen to this.'
            : 'Only ${nameOfChat(_chat)} and you can listen to this.',
        onSend: _sendAlone,
        orElse: Composer(
          session: _session,
          channelId: null,
          controller: _text,
          focusNode: _writing,
          hint: 'Message ${nameOfChat(_chat)}',
          files: _chat.draftFiles,
          voiceDraft: _chat.voiceDraft,
          maxFileBytes: _session.server?.maxFileBytes,
          onMakePoll: null,
          onSendGif: _sendGif,
          onSendSticker: _sendSticker,
          onFindTime: null,
          onAddTask: null,
          onSend: _send,
          // Nobody sees who is typing in a private conversation.
          onTyped: (_) {},
          takesFocus: _holdBefore == null && !_hasBeenHeld,
        ),
      ),
    ],
  );

  /// Whether something stood in place of the message box. It must not take the focus by
  /// itself afterwards.
  bool _hasBeenHeld = false;

  Widget _bottom(BuildContext context) {
    final instead = insteadOfWriting(
      context,
      _session,
      _chat,
      onGone: widget.onGone,
    );
    if (instead == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (asksToConnectIn(_session, _chat))
            AskToConnect(session: _session, chat: _chat),
          // Keeps the box and its cursor when the question goes away.
          KeyedSubtree(key: _box, child: _composer(context)),
        ],
      );
    }
    _hasBeenHeld = true;
    return Focus(focusNode: _held, child: instead);
  }

  Widget _conversation(BuildContext context) {
    final palette = context.palette;
    return Column(
      children: [
        Expanded(
          child: StickerScope(
            onSend: mayWriteIn(_session, _chat) ? _sendSticker : null,
            child: ChatMessages(
              key: _messages,
              session: _session,
              chat: _chat,
              target: widget.target,
              mayWrite: mayWriteIn(_session, _chat),
              onReply: _reply,
              onDetails: _openDetails,
            ),
          ),
        ),
        Flexible(
          flex: 0,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.6,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(palette.inset, 0, palette.inset, 18),
              // The newest line stays in sight with large text.
              reverse: true,
              child: _bottom(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _private(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Who can read this',
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: palette.muted,
          iconColor: palette.muted,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(48, 28),
          textStyle: TextStyle(fontFamily: palette.buttonFont, fontSize: 15),
        ),
        onPressed: () => unawaited(showWhoCanRead(context, _session, _chat)),
        icon: const Icon(Icons.lock_outline, size: 16),
        label: const Text('Private'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_chat, _session, _session.direct]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        const detailsWidth = 320.0;
        final isWide = box.maxWidth >= detailsWidth + 400;
        final isSideOpen = widget.side != ChatSide.none;
        if (isSideOpen && !isWide) {
          return _side(context, isWide: false);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(
                    title: nameOfChat(_chat),
                    detail: '',
                    leading: ChatPicture(_chat, size: 28),
                    // A group that broke a rule is not.
                    beside: _chat.hold is HoldNotPrivate
                        ? null
                        : _private(context),
                    onBack: widget.onBack,
                    actions: [
                      IconButton(
                        tooltip: 'Details',
                        isSelected: isSideOpen,
                        onPressed: () =>
                            isSideOpen ? _closeSide() : _openDetails(),
                        icon: const Icon(Icons.info_outline),
                      ),
                    ],
                  ),
                  Expanded(child: _conversation(context)),
                ],
              ),
            ),
            if (isSideOpen)
              Container(
                width: detailsWidth,
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: context.palette.line)),
                ),
                child: _side(context, isWide: true),
              ),
          ],
        );
      },
    ),
  );

  void _closeSide() => widget.onSide(ChatSide.none);

  void _showMessage(String id, {required bool isWide}) {
    if (isWide) {
      unawaited(_messages.currentState?.goTo(id));
      return;
    }
    _closeSide();
    // The messages are there again with the next frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_messages.currentState?.goTo(id)),
    );
  }

  Widget _side(BuildContext context, {required bool isWide}) {
    final areFiles = widget.side == ChatSide.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: areFiles ? 'Files' : 'Details',
          detail: '',
          inset: 16,
          onBack: areFiles
              ? _openDetails
              : isWide
              ? null
              : _closeSide,
          onClose: isWide ? _closeSide : null,
          closeTooltip: areFiles ? 'Close files' : 'Close details',
        ),
        Expanded(
          child: areFiles
              ? ChatFiles(
                  session: _session,
                  chat: _chat,
                  onMessage: (id) => _showMessage(id, isWide: isWide),
                )
              : ChatDetails(
                  session: _session,
                  chat: _chat,
                  onFiles: () => widget.onSide(ChatSide.files),
                  onGone: widget.onGone,
                ),
        ),
      ],
    );
  }
}

/// What stands at the start of every conversation.
class WhoCanRead extends StatelessWidget {
  const WhoCanRead(this.chat, {super.key});

  final DirectChat chat;

  static String titleOf(DirectChat chat) => chat.isGroup
      ? 'Only the people in this group can read this'
      : 'Only ${nameOfChat(chat)} and you can read this';

  static const text =
      'Messages and files are encrypted between your devices. The server knows who '
      'writes to whom, when and how much, but not what.';

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 640),
    child: DirectCard(
      icon: Icons.lock_outline,
      title: titleOf(chat),
      text: text,
      isRead: false,
    ),
  );
}

Future<void> showWhoCanRead(
  BuildContext context,
  Session session,
  DirectChat chat,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(WhoCanRead.titleOf(chat)),
    content: const SizedBox(
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Text(WhoCanRead.text, style: TextStyle(fontSize: 16, height: 1.5)),
          WhatServerKnows(),
        ],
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

/// Everything that the server learns about a conversation.
class WhatServerKnows extends StatelessWidget {
  const WhatServerKnows({super.key});

  static const _all = [
    'Who is in it, since when, and who left',
    'Which device sent something, when, and about how long it was',
    'That something makes no notification, such as a reaction',
    'The size of a file, who loaded it, and when',
    'How far you have read. It tells nobody else',
    'Whom you blocked, and who may write to you',
    'The internet address of your device. If you connect directly to someone, they '
        'can see it too',
  ];

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      const PageHeading('What the server knows', size: 16),
      for (final one in _all)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const ExcludeSemantics(
              child: Text('•', style: TextStyle(fontSize: 15)),
            ),
            Expanded(child: Text(one, style: const TextStyle(fontSize: 15))),
          ],
        ),
      Text(
        'It never has the text, what is in a file, a reaction or the name of a '
        'group.',
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ],
  );
}
