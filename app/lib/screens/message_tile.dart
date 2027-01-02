import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_messages.dart';
import '../ai/models.dart';
import '../api/models.dart';
import '../celebrations/celebration_card.dart';
import '../celebrations/celebration_words.dart';
import '../decisions/decisions_scope.dart';
import '../incidents/incident_parts.dart' show timelineIcon;
import '../incidents/incidents_scope.dart';
import '../incidents/write_up_card.dart';
import '../files/file_list.dart';
import '../link_previews/preview_cards.dart';
import '../free_times/free_view.dart';
import '../free_times/free_words.dart' show askedText, freeIcon;
import '../files/line_link.dart';
import '../forms/form_view.dart';
import '../game_news/game_news.dart';
import '../game_news/news_post.dart';
import '../game_votes/game_vote.dart';
import '../game_votes/vote_view.dart';
import '../game_votes/vote_words.dart';
import '../message_body/message_body.dart';
import '../message_body/message_copying.dart';
import '../message_body/spoilers.dart';
import '../permissions/navigation.dart';
import '../permissions/person_menu.dart';
import '../permissions/ranks.dart';
import '../polls/poll_view.dart';
import '../profiles/person_name.dart';
import '../profiles/person_picture.dart';
import '../reactions/reaction_dialogs.dart';
import '../reactions/reaction_row.dart';
import '../reports/report_window.dart';
import '../state/session.dart';
import '../state/streams.dart';
import '../state/timeline.dart';
import '../streamer_mode/streamer_mode.dart';
import '../tabletop/roll_card.dart';
import '../theme/palette.dart';
import '../theme/people_look.dart';
import '../times/moment.dart';
import 'mentions.dart';
import 'menu_parts.dart';
import 'parts.dart';
import 'pins_view.dart';

String timeOf(BuildContext context, DateTime time) =>
    TimeOfDay.fromDateTime(time).format(context);

String repliesText(int count) => count == 1 ? '1 reply' : '$count replies';

/// One message, with what can be done to it.
///
/// A timeline keeps it as long as nothing changes that the timeline knows about. So list
/// whatever else this reads from [session] in `_aroundTiles` there.
class MessageTile extends StatefulWidget {
  const MessageTile({
    super.key,
    required this.session,
    required this.message,
    this.isInThread = false,
    this.follows = false,
    this.mayReact = false,
    this.mayModerate = false,
    this.mayStopAi = false,
    required this.onReact,
    this.onEdit,
    this.onEndPoll,
    this.onEndGameVote,
    this.onShowFreeList,
    this.onTakeFreeBack,
    this.onTakeMineOut,
    this.onPin,
    this.onDecide,
    this.onAddToTimeline,
    this.onMakeTask,
    this.onShowTask,
    this.onSaveCommand,
    this.onChangeNews,
    this.onDelete,
  });

  final Session session;
  final Message message;
  final bool isInThread;

  /// Whether it goes under the picture and name of the message above.
  final bool follows;
  final bool mayReact;

  /// Whether this person may remove the reactions of others.
  final bool mayModerate;

  /// Whether this person may take others' questions to the AI out of the line.
  final bool mayStopAi;
  final React onReact;

  /// Null when this person may not.
  final VoidCallback? onEdit;

  /// Ends the poll of the message before its time.
  final VoidCallback? onEndPoll;

  /// Ends the vote on a game night of the message before its time.
  final VoidCallback? onEndGameVote;

  /// Shows the half hours that the message asks about as a list.
  final VoidCallback? onShowFreeList;

  /// Deletes what the person answered to when they are free.
  final VoidCallback? onTakeFreeBack;

  /// Takes this person out of a message about people's days.
  final VoidCallback? onTakeMineOut;

  /// Pins the message to its channel, or takes that back.
  final VoidCallback? onPin;

  /// Marks the message as what was decided.
  final VoidCallback? onDecide;

  /// Puts the message into the timeline of what broke.
  final VoidCallback? onAddToTimeline;

  /// Makes a task from the message.
  final VoidCallback? onMakeTask;

  /// Shows the open task that was made from it. Then nobody makes a second one by accident.
  final VoidCallback? onShowTask;

  /// Saves the text as a short command of this person.
  final VoidCallback? onSaveCommand;

  /// Opens the list of games with news.
  final VoidCallback? onChangeNews;
  final VoidCallback? onDelete;

  @override
  State<MessageTile> createState() => _MessageTileState();
}

class _MessageTileState extends State<MessageTile> {
  final _menuFocus = FocusNode();
  bool _isPointedAt = false;

  @override
  void initState() {
    super.initState();
    _menuFocus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  EmojiList? get _ownEmoji => widget.session.emojiIn(widget.message.channelId);

  /// What someone gets who copies the message.
  String _textOf(Message message) => [
    if (message.celebration case final about? when widget.session.triesLater)
      celebrationText(about, message.authorName)
    else
      message.words,
    if (message.freeTimes case final times?) askedText(context, times.days),
    for (final answer in message.poll?.answers ?? const <PollAnswer>[])
      '- ${answer.text}',
    for (final time in message.gameVote?.times ?? const <VotedTime>[])
      '- ${voteTimeText(context, time.startsAt, widget.session.events.now())}',
  ].join('\n');

  Future<void> _addReaction() async {
    final chosen = await chooseEmoji(
      context,
      own: _ownEmoji,
      serverName: widget.session.server?.name,
    );
    if (chosen == null || !mounted) return;
    widget.onReact(chosen.emoji, reacted: true, customId: chosen.customId);
  }

  void _showReactions() => unawaited(
    showReactions(
      context,
      api: widget.session.api,
      messageId: widget.message.id,
      ownId: widget.session.account.id,
      mayRemove: widget.mayModerate,
      own: _ownEmoji,
    ),
  );

  bool get _mayReport =>
      !widget.message.isDeleted &&
      widget.session.mayReport(widget.message.authorId);

  /// Several things can be wrong with a message that has files.
  Widget _reportRow() {
    final message = widget.message;
    void report(ReportSubject subject) =>
        unawaited(showReportWindow(context, widget.session, subject));
    if (message.files.isEmpty) {
      return reportRow(() => report(ReportedMessage(message)));
    }
    if (message.files case [final file] when message.body.isEmpty) {
      return reportRow(() => report(ReportedFile(message, file)));
    }
    return SubmenuButton(
      leadingIcon: const Icon(reportIcon),
      menuChildren: [
        MenuRow(
          icon: Icons.chat_bubble_outline,
          text: 'The whole message',
          onPressed: () => report(ReportedMessage(message)),
        ),
        for (final (at, file) in message.files.indexed)
          MenuRow(
            icon: Icons.insert_drive_file_outlined,
            text: spoilerShape(context, file) == null
                ? file.name
                : 'File ${at + 1}, a spoiler',
            onPressed: () => report(ReportedFile(message, file)),
          ),
      ],
      child: const Text('Report'),
    );
  }

  /// Opens the list at the decision that this message is. Null if it is none.
  VoidCallback? _showDecision() {
    final decision = widget.message.decision;
    final show = DecisionsScope.of(context);
    final channel = widget.session.channelHere(widget.message.channelId);
    if (decision == null || show == null || channel == null) return null;
    return () => show(channel, id: decision.id);
  }

  /// Opens the timeline that the message is in. Null if it is in none.
  VoidCallback? _showTimeline() {
    final message = widget.message;
    final show = IncidentsScope.of(context);
    final channel = widget.session.channelHere(message.channelId);
    if (!message.isInTimeline || show == null || channel == null) return null;
    return widget.session.incidentOf(channel) == null
        ? null
        : () => show(channel);
  }

  Widget _menu() {
    final session = widget.session;
    final message = widget.message;
    final about = personActions(context, session, message.authorId);
    final showDecision = _showDecision();
    final keep = [
      if (showDecision != null)
        MenuRow(
          icon: decisionIcon,
          text: 'Show the decision',
          onPressed: showDecision,
        )
      else if (widget.onDecide case final decide? when !message.isDeleted)
        MenuRow(icon: decisionIcon, text: 'Mark as decided', onPressed: decide),
      if (widget.onShowTask case final show? when !message.isDeleted)
        MenuRow(
          icon: Icons.check_box_outlined,
          text: 'Show its task',
          onPressed: show,
        )
      else if (widget.onMakeTask case final make? when !message.isDeleted)
        MenuRow(
          icon: Icons.check_box_outlined,
          text: 'Make a task',
          onPressed: make,
        ),
      if (widget.onAddToTimeline case final add? when !message.isDeleted)
        MenuRow(
          icon: timelineIcon,
          text: 'Add to the timeline',
          onPressed: add,
        ),
      if (widget.onSaveCommand case final save? when !message.isDeleted)
        MenuRow(
          icon: Icons.short_text,
          text: 'Save as a short command',
          onPressed: save,
        ),
    ];
    final news = session.showsGameNews ? message.news : null;
    final items = menuGroups([
      [
        if (widget.mayReact && !message.isDeleted)
          MenuRow(
            icon: Icons.add_reaction_outlined,
            text: 'Add a reaction',
            onPressed: () => unawaited(_addReaction()),
          ),
        if (message.reactions.isNotEmpty)
          MenuRow(
            icon: Icons.emoji_emotions_outlined,
            text: 'See who reacted',
            onPressed: _showReactions,
          ),
      ],
      [
        if (!widget.isInThread && !message.isDeleted)
          MenuRow(
            icon: Icons.forum_outlined,
            text: 'Reply in a thread',
            onPressed: () => session.openThread(message),
          ),
        if (news?.page case final page?)
          MenuRow(
            icon: Icons.copy_outlined,
            text: 'Copy the address',
            onPressed: () => Clipboard.setData(ClipboardData(text: '$page')),
          ),
        if (message.body.isNotEmpty && news == null)
          MenuRow(
            icon: Icons.copy_outlined,
            text: 'Copy text',
            onPressed: () => Clipboard.setData(
              ClipboardData(
                text: readMentions(_textOf(message), session.usernameOf),
              ),
            ),
          ),
        if (momentsIn(withoutSpoilers(message.body))
            case [final first, ...final others] when session.triesLater)
          MenuRow(
            icon: Icons.schedule,
            text: others.isEmpty ? 'Copy the time' : 'Copy the times',
            onPressed: () => Clipboard.setData(
              ClipboardData(
                text: [
                  // With the zone, or it would be another time for someone elsewhere.
                  for (final moment in [first, ...others]) writeMoment(moment),
                ].join('\n'),
              ),
            ),
          ),
        if (widget.onEdit case final edit? when !message.isDeleted)
          MenuRow(icon: Icons.edit_outlined, text: 'Edit', onPressed: edit),
        if (widget.onEndPoll case final end? when !message.isDeleted)
          MenuRow(
            icon: Icons.timer_off_outlined,
            text: 'End the poll',
            onPressed: end,
          ),
        if (widget.onEndGameVote case final end? when !message.isDeleted)
          MenuRow(
            icon: Icons.timer_off_outlined,
            text: 'End the vote',
            onPressed: end,
          ),
        if (widget.onShowFreeList case final show? when !message.isDeleted)
          MenuRow(icon: freeIcon, text: 'Show as a list', onPressed: show),
        if (widget.onTakeFreeBack case final take? when !message.isDeleted)
          MenuRow(
            icon: Icons.event_busy_outlined,
            text: 'Delete your times',
            onPressed: take,
          ),
      ],
      if (widget.onTakeMineOut case final takeOut? when !message.isDeleted)
        [
          MenuRow(
            icon: Icons.visibility_off_outlined,
            text: 'Take mine out',
            onPressed: takeOut,
          ),
          if (ServerNavigation.openOwnDaysOf(context) case final show?)
            MenuRow(
              icon: Icons.settings_outlined,
              text: 'My days…',
              onPressed: show,
            ),
        ],
      [
        if (about.isNotEmpty)
          SubmenuButton(
            leadingIcon: const Icon(Icons.person_outline),
            menuChildren: about,
            child: Text(session.nameOf(message.authorId)),
          ),
      ],
      [if (_mayReport) _reportRow()],
      [
        if (widget.onPin case final pin? when !message.isDeleted)
          MenuRow(
            icon: Icons.push_pin_outlined,
            text: message.isPinned ? 'Unpin' : 'Pin to this channel',
            onPressed: pin,
          ),
        if (keep.isNotEmpty)
          SubmenuButton(
            leadingIcon: const Icon(Icons.bookmark_outline),
            menuChildren: keep,
            child: const Text('Keep'),
          ),
      ],
      [
        if (widget.onChangeNews case final change? when news != null)
          MenuRow(
            icon: Icons.settings_outlined,
            text: 'Change game news…',
            onPressed: change,
          ),
        if (widget.onDelete case final delete? when !message.isDeleted)
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete',
            onPressed: delete,
            isHarmful: true,
          ),
      ],
    ]);
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    // Nothing hovers over a touch screen.
    final isShown = _isPointedAt || _menuFocus.hasFocus || isTouch;
    final time = timeOf(context, message.createdAt);
    if (widget.follows && isTouch) {
      items.insert(
        0,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text('Sent at $time'),
        ),
      );
    }
    final button = items.isEmpty
        ? const SizedBox(width: 40)
        : _menuButton(items, isShown: isShown, isTouch: isTouch);
    if (!widget.follows || isTouch) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The label of the message says it, and nobody wants to copy it.
        ExcludeSemantics(
          child: SelectionContainer.disabled(
            child: Opacity(
              opacity: isShown ? 1 : 0,
              child: Text(
                time,
                style: TextStyle(fontSize: 13, color: context.palette.muted),
              ),
            ),
          ),
        ),
        button,
      ],
    );
  }

  Widget _menuButton(
    List<Widget> items, {
    required bool isShown,
    required bool isTouch,
  }) {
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
          // No higher than a line of text, or it would push short messages apart.
          style: isTouch ? null : flatIconButton,
          icon: const Icon(Icons.more_horiz),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = widget.session;
    final message = widget.message;
    // Only the server can choose the kind, so nobody can write something that looks like this.
    if (!message.kind.isPost) {
      final answer = session.triesLater ? message.aiAnswer : null;
      return answer == null || message.isDeleted
          ? ServerLine(message: message)
          : AiAnswerTile(
              session: session,
              message: message,
              answer: answer,
              onDelete: widget.onDelete,
            );
    }
    final hasState =
        session.triesLater &&
        !message.isDeleted &&
        message.aiState != null &&
        message.aiState != AiState.answered;
    return MouseRegion(
      onEnter: (_) => setState(() => _isPointedAt = true),
      onExit: (_) => setState(() => _isPointedAt = false),
      child: CopiedLines(
        child: MessageFrame(
          authorId: message.authorId,
          isServer:
              message.kind == MessageKind.celebration && session.triesLater,
          name: message.authorId == session.account.id
              ? 'You'
              : message.authorName,
          nameColour: palette.roleOnMain(
            session.colourRoleOf(message.authorId)?.color,
          ),
          news: session.showsGameNews ? message.news : null,
          time: message.createdAt,
          detail: message.isEdited && !message.isDeleted ? 'edited' : null,
          isPinned: message.isPinned && PinsScope.of(context) != null,
          follows: widget.follows,
          trailing: _menu(),
          children: [
            if (message.isDeleted)
              Text(
                'This message was deleted.',
                style: TextStyle(fontSize: 16, color: palette.muted),
              )
            else if (message.poll case final poll? when session.showsPolls)
              PollView(session: session, message: message, poll: poll)
            else if (message.freeTimes case final times?
                when session.showsFreeTimes)
              FreeView(session: session, message: message, times: times)
            else if (message.writeUp case final writeUp?
                when session.triesLater)
              WriteUpCard(session: session, message: message, writeUp: writeUp)
            else if (message.gameVote case final vote?
                when session.showsGameVotes)
              GameVoteView(session: session, message: message, vote: vote)
            else
              MessageContent(
                session: session,
                message: message,
                paperFalls: !widget.isInThread,
              ),
            if (!message.isDeleted &&
                session.linkPreviewsOf(message).isNotEmpty)
              PreviewCards(
                session: session,
                message: message,
                mayRemove: widget.onDelete != null,
              ),
            if (_showDecision() case final show?)
              _KeptSign(
                icon: decisionIcon,
                text: message.decision!.replacedBy != null
                    ? 'Decided, replaced later'
                    : 'Decided',
                onPressed: show,
              ),
            if (_showTimeline() case final show?)
              _KeptSign(
                icon: timelineIcon,
                text: 'In the timeline',
                onPressed: show,
              ),
            if (message.reactions.isNotEmpty)
              ReactionRow(
                reactions: message.reactions,
                own: _ownEmoji,
                ownId: session.account.id,
                mayReact: widget.mayReact,
                onReact: widget.onReact,
                onAdd: () => unawaited(_addReaction()),
                onShowPeople: _showReactions,
              ),
            if (message.replyCount > 0 && !widget.isInThread)
              _Replies(session: session, message: message),
            if (hasState)
              AiQuestionState(
                session: session,
                question: message,
                mayStop: widget.mayStopAi,
              ),
          ],
        ),
      ),
    );
  }
}

/// The emoji in [message] that are still there, by the names in its text. Null where nothing
/// shows emoji of servers.
Map<String, ServerEmoji>? emojiOfMessage(Session session, Message message) {
  final now = session.emojiIn(message.channelId);
  if (now == null) return null;
  return {
    for (final MapEntry(key: name, value: id) in message.emoji.entries)
      name: ?now.byId[id],
  };
}

/// The text and the files of a message. Nobody can vote here.
class MessageContent extends StatelessWidget {
  const MessageContent({
    super.key,
    required this.session,
    required this.message,
    this.foundInPictures = const {},
    this.paperFalls = false,
  });

  final Session session;
  final Message message;

  /// The files whose words a search found.
  final Set<String> foundInPictures;

  /// Whether the paper of a message about people's days falls at the first look.
  final bool paperFalls;

  /// Those that do not stand among the answers of a form.
  List<SharedFile> get _files {
    final inForm = session.showsForms ? message.form?.fileIds : null;
    return [
      for (final file in message.files)
        if (!(inForm?.contains(file.id) ?? false)) file,
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      if (message.isStream)
        Text(
          '${message.isVideo ? 'Video' : 'Stream'}: ${streamTitle(message)}',
          style: const TextStyle(fontSize: 16),
        )
      else if (message.roll case final roll? when session.triesLater)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: RollCard(roll: roll, name: session.nameOf(message.authorId)),
        )
      else if (message.celebration case final about? when session.triesLater)
        CelebrationCard(
          session: session,
          message: message,
          about: about,
          falls: paperFalls,
        )
      else if (message.news case final news? when session.showsGameNews)
        NewsPost(news)
      else if (message.poll != null && session.showsPolls)
        PollName(session: session, message: message)
      else if (message.freeTimes != null && session.showsFreeTimes)
        FreeName(session: session, message: message)
      else if (message.gameVote case final vote? when session.showsGameVotes)
        GameVoteName(vote)
      else if (message.form case final form? when session.showsForms)
        FormView(session: session, message: message, form: form)
      else if (message.body.isNotEmpty)
        ReadableWidth(
          child: MessageBody(
            text: message.body,
            mentionName: session.nameOf,
            emoji: emojiOfMessage(session, message),
            hasMoments: session.triesLater,
            hasSpoilers: session.triesLater,
          ),
        ),
      if (_files case final files when files.isNotEmpty)
        FileList(
          api: session.api,
          files: files,
          author: session.nameOf(message.authorId),
          linkTo: (file, line) => LineLink(
            server: session.address.authority,
            messageId: message.id,
            fileId: file.id,
            line: line,
          ),
          words: (
            api: session.api,
            isOwn: message.authorId == session.account.id,
            found: foundInPictures,
          ),
        ),
    ],
  );
}

/// Keeps lines of text short enough to read in a wide window.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxWidth: MediaQuery.textScalerOf(context).scale(16) * 47.5,
    ),
    child: child,
  );
}

/// A picture, a name and a time, with something under them.
class MessageFrame extends StatelessWidget {
  const MessageFrame({
    super.key,
    required this.authorId,
    this.isServer = false,
    required this.name,
    this.nameColour,
    this.news,
    required this.time,
    this.detail,
    this.isPinned = false,
    this.trailing,
    this.follows = false,
    required this.children,
  });

  final String authorId;

  /// Whether the server itself wrote it, so that it has the sign of Null9 as its picture.
  final bool isServer;
  final String name;

  /// Null for the usual one.
  final Color? nameColour;

  /// Set for news of a game, which nobody wrote. It has a sign in place of a picture.
  final GamePost? news;
  final DateTime time;
  final String? detail;

  /// Whether it says that the message is pinned.
  final bool isPinned;
  final Widget? trailing;

  /// Whether it goes under the picture and name of the message above. Only a screen reader
  /// gets [name] and [time] then.
  final bool follows;
  final List<Widget> children;

  /// Whether the name is one that says nothing about anyone.
  bool get _isNobody =>
      authorId == deletedAccountId && news == null && !isServer;

  bool get _hasSigns => detail != null || isPinned;

  /// What stands beside the time.
  List<Widget> _signs(TextStyle small) => [
    if (detail case final detail?) Text(detail, style: small),
    if (isPinned)
      // Nobody wants to copy it.
      SelectionContainer.disabled(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(Icons.push_pin_outlined, size: 14, color: small.color),
            Text('Pinned', style: small),
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 13, color: palette.muted);
    if (palette.hasLines) return _line(context, small);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Its letter is no part of what someone copies.
        if (follows)
          SizedBox(width: palette.picture)
        else
          SelectionContainer.disabled(
            child: isServer
                ? const _ServerPicture()
                : news == null
                ? PersonPicture(
                    id: authorId,
                    name: name,
                    size: palette.picture,
                    opensProfile: true,
                    // The list of people leads there too.
                    takesFocus: false,
                  )
                : Container(
                    width: palette.picture,
                    height: palette.picture,
                    decoration: BoxDecoration(
                      color: palette.selection,
                      borderRadius: palette.corners,
                    ),
                    child: Icon(newsIcon, size: palette.picture * 0.55),
                  ),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: palette.nameGap,
            children: [
              if (!follows)
                ExcludeSemantics(
                  excluding: news != null,
                  child: Wrap(
                    spacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      PersonName(
                        name,
                        id: authorId,
                        style:
                            PeopleLook.of(context)?.name ??
                            const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                        roleColour: _isNobody ? palette.muted : nameColour,
                      ),
                      Text(timeOf(context, time), style: small),
                      ..._signs(small),
                    ],
                  ),
                ),
              ...children,
              if (follows && _hasSigns)
                Wrap(spacing: 10, children: [..._signs(small)]),
            ],
          ),
        ),
        ?trailing,
      ],
    );
    return follows || news != null
        ? Semantics(
            container: true,
            explicitChildNodes: true,
            label: _spoken(context),
            child: row,
          )
        : row;
  }

  /// What a screen reader says in place of the name and the time, and of what [NewsPost] shows.
  String _spoken(BuildContext context) => [
    name,
    if (news case final news?) ...[
      StreamerScope.safeText(context, news.name),
      StreamerScope.safeText(context, news.title),
    ],
    timeOf(context, time),
  ].join(', ');

  /// The time, the name and what was written, in columns.
  Widget _line(BuildContext context, TextStyle small) {
    final palette = context.palette;
    final scaler = MediaQuery.textScalerOf(context);
    final when = timeOf(context, time);
    Widget who({int? maxLines, TextOverflow? overflow}) => PersonName(
      name,
      id: authorId,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: palette.warning,
      ),
      roleColour: _isNobody ? palette.muted : nameColour,
      maxLines: maxLines,
      overflow: overflow,
    );
    final said = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: palette.nameGap,
      children: [
        ...children,
        if (_hasSigns) Wrap(spacing: 10, children: [..._signs(small)]),
      ],
    );
    // On a phone, columns would leave a word or two for each line.
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (isNarrow)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!follows)
                  ExcludeSemantics(
                    excluding: news != null,
                    child: Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(when, style: small),
                        who(),
                      ],
                    ),
                  ),
                said,
              ],
            ),
          )
        else ...[
          SizedBox(
            width: scaler.scale(66),
            child: Padding(
              // On the line of the name, whose letters are larger.
              padding: const EdgeInsets.only(top: 3),
              child: follows
                  ? null
                  : ExcludeSemantics(
                      excluding: news != null,
                      child: Text(
                        when,
                        maxLines: 1,
                        softWrap: false,
                        style: small,
                      ),
                    ),
            ),
          ),
          SizedBox(
            width: scaler.scale(96),
            child: follows
                ? null
                : ExcludeSemantics(
                    excluding: news != null,
                    child: who(maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
          ),
          Expanded(child: said),
        ],
        ?trailing,
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: follows || news != null ? _spoken(context) : null,
      child: row,
    );
  }
}

/// Stands where the picture of a person would.
class _ServerPicture extends StatelessWidget {
  const _ServerPicture();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ExcludeSemantics(
      child: Container(
        width: palette.picture,
        height: palette.picture,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.list,
          borderRadius: Avatar.cornersOf(context, palette.picture),
        ),
        child: Mark(width: palette.picture * 0.66),
      ),
    );
  }
}

/// Says below a message where else it is kept, and leads there.
class _KeptSign extends StatelessWidget {
  const _KeptSign({
    required this.icon,
    required this.text,
    required this.onPressed,
  });

  final IconData icon;
  final String text;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    // Nobody wants to copy it.
    return SelectionContainer.disabled(
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: context.palette.muted,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: Size(48, isTouch ? 40 : 26),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(
          text,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.normal,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    );
  }
}

class _Replies extends StatelessWidget {
  const _Replies({required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final by = message.lastReplyBy;
    final at = message.lastReplyAt;
    // Deleted messages don't count here, so nobody else can have this id.
    final isFromAi = by == deletedAccountId;
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        backgroundColor: palette.panel,
        side: BorderSide(color: palette.line),
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      onPressed: () => session.openThread(message),
      child: Text.rich(
        TextSpan(
          text: message.replyCount == 1 && isFromAi
              ? '1 answer'
              : repliesText(message.replyCount),
          children: [
            if (by != null && at != null)
              TextSpan(
                text:
                    '  Last from '
                    '${isFromAi
                        ? 'the AI'
                        : by == session.account.id
                        ? 'you'
                        : session.nameOf(by)}, '
                    '${timeOf(context, at)}',
                style: TextStyle(
                  color: palette.muted,
                  fontWeight: FontWeight.normal,
                ),
              ),
          ],
        ),
        style: const TextStyle(fontSize: 14),
      ),
    );
  }
}

/// A message that the server does not have yet.
class PendingTile extends StatelessWidget {
  const PendingTile({
    super.key,
    required this.session,
    required this.message,
    this.follows = false,
    required this.onRetry,
    required this.onTakeBack,
  });

  final Session session;
  final PendingMessage message;

  /// As in [MessageTile].
  final bool follows;
  final VoidCallback onRetry;
  final VoidCallback onTakeBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CopiedLines(
      child: MessageFrame(
        authorId: session.account.id,
        name: 'You',
        nameColour: palette.roleOnMain(
          session.colourRoleOf(session.account.id)?.color,
        ),
        time: message.createdAt,
        follows: follows,
        children: [
          if (message.body.isNotEmpty)
            ReadableWidth(
              child: MessageBody(
                text: message.body,
                mentionName: session.nameOf,
                emoji: session.emojiOf(session.serverId)?.byName,
                hasMoments: session.triesLater,
                hasSpoilers: session.triesLater,
              ),
            ),
          for (final file in message.files)
            Text('${file.name}, ${sizeText(file.size)}'),
          if (message.problem case final problem?) ...[
            Problem('Not sent. $problem'),
            Wrap(
              spacing: 8,
              children: [
                TextButton(onPressed: onRetry, child: const Text('Try again')),
                TextButton(
                  onPressed: onTakeBack,
                  child: const Text('Change it'),
                ),
              ],
            ),
          ] else ...[
            Text(
              message.isWaiting
                  ? 'Waiting to send'
                  : switch (message.progress) {
                      final progress? when message.isUploading =>
                        'Sending… ${(progress * 100).floor()}%',
                      _ => 'Sending…',
                    },
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
            if (message.isUploading)
              TextButton(onPressed: onTakeBack, child: const Text('Cancel')),
          ],
        ],
      ),
    );
  }
}

/// Something in a list that opens a message.
class OpenableMessage extends StatelessWidget {
  const OpenableMessage({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    // Not merged, or a screen reader could not reach the buttons and links inside.
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: context.palette.corners,
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    ),
  );
}
