import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../direct/direct_words.dart';
import '../message_body/message_body.dart';
import '../permissions/names.dart';
import '../polls/poll_times.dart';
import '../profiles/person_picture.dart';
import '../screens/message_tile.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/people_look.dart';
import 'catch_up.dart';
import 'models.dart';

/// The private conversations with something unread.
List<DirectChat> unreadChats(Session session) => [
  for (final chat in session.readyDirect?.chats ?? const <DirectChat>[])
    if (chat.unread > 0) chat,
];

/// Does [change], and says so if it did not work. Answers whether it did.
Future<bool> _attempt(
  BuildContext context,
  Future<void> Function() change,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change();
    return true;
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return false;
  }
}

/// Ticks off everything that is there. It can be undone, so it asks nothing.
class AllSeenButton extends StatelessWidget {
  const AllSeenButton(this.catchUp, {super.key});

  final CatchUp catchUp;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: catchUp,
    builder: (context, _) {
      if (!catchUp.hasEntries) return const SizedBox.shrink();
      void press() => unawaited(_attempt(context, catchUp.seeAll));
      // The words would leave no room for the title of the page.
      if (hasLargeText(context) &&
          MediaQuery.sizeOf(context).width < phoneWidth) {
        return IconButton.outlined(
          tooltip: 'All seen',
          onPressed: press,
          icon: const Icon(Icons.done_all),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: OutlinedButton.icon(
          onPressed: press,
          icon: const Icon(Icons.check, size: 20),
          label: const Text('All seen'),
        ),
      );
    },
  );
}

/// What was meant for the person since they last looked, from all servers.
class CatchUpView extends StatefulWidget {
  const CatchUpView({
    super.key,
    required this.session,
    required this.catchUp,
    required this.onOpen,
    required this.onDirect,
  });

  final Session session;
  final CatchUp catchUp;

  /// Brings a message on screen. Answers whether that worked out.
  final Future<bool> Function(Message message) onOpen;

  /// Opens what is unread in private conversations.
  final VoidCallback onDirect;

  @override
  State<CatchUpView> createState() => _CatchUpViewState();
}

class _CatchUpViewState extends State<CatchUpView> {
  late final ScrollController _scroll;

  /// The list is gone before this is.
  double _offset = 0;
  final Map<String, FocusNode> _focus = {};

  CatchUp get _catchUp => widget.catchUp;
  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _catchUp.open();
    _offset = _catchUp.offset;
    _scroll = ScrollController(initialScrollOffset: _offset)
      ..addListener(() => _offset = _scroll.offset);
  }

  @override
  void dispose() {
    _catchUp.close(_offset);
    _scroll.dispose();
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// The channel with the newest entry first, and in each channel the newest entry. Each page
  /// by itself, so that loading more moves nothing.
  List<CatchUpEntry> _inOrder(List<CatchUpEntry> batch) {
    final byChannel = <String, List<CatchUpEntry>>{};
    for (final one in batch) {
      (byChannel[one.message.channelId] ??= []).add(one);
    }
    return [for (final some in byChannel.values) ...some];
  }

  /// Moves the keyboard [step] entries on. Answers whether there was one.
  bool _move(CatchUpEntry from, int step) {
    final all = [
      for (final batch in _catchUp.batches)
        for (final one in _inOrder(batch))
          if (one == from || one != _catchUp.ticked) one.key,
    ];
    final at = all.indexOf(from.key) + step;
    if (at < 0 || at >= all.length) return false;
    final node = _focus[all[at]];
    if (node?.context == null) return false;
    node!.requestFocus();
    return true;
  }

  Future<void> _tick(CatchUpEntry entry) async {
    if (!_move(entry, 1)) _move(entry, -1);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        'Seen, undo available',
        TextDirection.ltr,
      ),
    );
    await _attempt(context, () => _catchUp.tick(entry));
  }

  Future<void> _open(CatchUpEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    final catchUp = _catchUp;
    // A poll stays until the person answers it.
    final ticks = entry.kind != CatchUpKind.poll;
    if (!await widget.onOpen(entry.message) || !ticks) return;
    try {
      await catchUp.tickOpened(entry);
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  void _showNew() {
    _catchUp.showNew();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _heading(String channelId) {
    final palette = context.palette;
    final place = _session.placeOf(channelId);
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    return Padding(
      padding: EdgeInsets.only(top: palette.headingTop, bottom: 8),
      child: Semantics(
        header: true,
        child: Row(
          spacing: 8,
          children: [
            Icon(
              place?.channel.kind == ChannelKind.voice
                  ? Icons.volume_up_outlined
                  : Icons.tag,
              size: 18,
              color: palette.muted,
            ),
            Flexible(
              child: Text.rich(
                TextSpan(
                  text: place?.channel.name ?? 'A channel',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                  children: [
                    if (place != null)
                      TextSpan(
                        text: '  ${place.server.name}',
                        style: muted.copyWith(fontWeight: FontWeight.normal),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(CatchUpEntry entry) => Padding(
    key: ValueKey(entry.key),
    padding: const EdgeInsets.only(bottom: 6),
    child: entry == _catchUp.ticked
        ? _Ticked(
            text:
                'Seen: ${entry.message.authorName} in '
                '${_session.placeOf(entry.message.channelId)?.channel.name ?? 'a channel'}',
            onUndo: () => unawaited(_attempt(context, _catchUp.untick)),
          )
        : CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  unawaited(_tick(entry)),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _move(entry, 1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _move(entry, -1),
            },
            child: _Entry(
              session: _session,
              entry: entry,
              focusNode: _focus[entry.key] ??= FocusNode(),
              onOpen: () => unawaited(_open(entry)),
              onTick: () => unawaited(_tick(entry)),
            ),
          ),
  );

  Widget _end() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Text(
      'This page goes back 30 days.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 15, color: context.palette.muted),
    ),
  );

  List<Widget> _items() {
    final rows = <Widget>[];
    for (final batch in _catchUp.batches) {
      String? channelId;
      for (final entry in _inOrder(batch)) {
        if (entry.message.channelId != channelId) {
          channelId = entry.message.channelId;
          rows.add(_heading(channelId));
        }
        rows.add(_row(entry));
      }
    }
    final allSeen = _catchUp.allSeen;
    return [
      ...rows,
      if (allSeen != null)
        _CaughtUp(
          icon: Icons.check,
          text: allSeen.count == 1
              ? '1 entry was ticked off.'
              : '${allSeen.count} entries were ticked off.',
          onUndo: () => unawaited(_attempt(context, _catchUp.unseeAll)),
        )
      else if (_catchUp.hasMore)
        _More(key: ValueKey(_catchUp.batches.length), load: _catchUp.loadMore)
      else if (rows.isEmpty)
        const _CaughtUp(
          icon: Icons.inbox_outlined,
          text:
              'Mentions, replies and open polls of the last 30 days show here.',
        )
      else
        _end(),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_catchUp, _session.direct]),
    builder: (context, _) {
      final palette = context.palette;
      final problem = _catchUp.problem;
      if (!_catchUp.isLoaded && problem == null) {
        return const Center(child: Text('Loading…'));
      }
      final waiting = _catchUp.waiting;
      final chats = unreadChats(_session);
      final items = [
        if (chats.isNotEmpty) _Private(chats, onPressed: widget.onDirect),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Note(
              text: '${problem.message} Something may be missing here.',
              action: OutlinedButton(
                onPressed: () => unawaited(_catchUp.load()),
                child: const Text('Try again'),
              ),
            ),
          ),
        if (_catchUp.isLoaded) ..._items(),
      ];
      return Stack(
        children: [
          ListView.builder(
            controller: _scroll,
            padding: palette.page(),
            itemCount: items.length,
            itemBuilder: (context, at) => Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: SizedBox(width: double.infinity, child: items[at]),
              ),
            ),
          ),
          // Over the list, or it would push everything down when it shows up.
          if (waiting > 0)
            Align(
              alignment: Alignment.topCenter,
              child: Semantics(
                liveRegion: true,
                child: FilledButton.icon(
                  onPressed: _showNew,
                  icon: const Icon(Icons.arrow_upward, size: 20),
                  label: Text('$waiting new'),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Loads what is older once it comes near the screen.
class _More extends StatefulWidget {
  const _More({super.key, required this.load});

  final Future<void> Function() load;

  @override
  State<_More> createState() => _MoreState();
}

class _MoreState extends State<_More> {
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await widget.load();
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: switch (_problem) {
      final problem? => Note(
        text: problem,
        action: OutlinedButton(
          onPressed: () {
            setState(() => _problem = null);
            unawaited(_load());
          },
          child: const Text('Try again'),
        ),
      ),
      null => const Text('Loading more…', textAlign: TextAlign.center),
    },
  );
}

/// How much is unread in private conversations. The server does not know that.
class _Private extends StatelessWidget {
  const _Private(this.chats, {required this.onPressed});

  final List<DirectChat> chats;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = chats.fold(0, (sum, chat) => sum + chat.unread);
    final names = [for (final chat in chats) nameOfChat(chat)];
    final from = names.length > 3
        ? '${names.take(2).join(', ')} and ${names.length - 2} others'
        : listed(names);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.text,
          side: BorderSide(color: palette.line),
          padding: const EdgeInsets.all(14),
        ),
        onPressed: onPressed,
        child: Row(
          spacing: 12,
          children: [
            const Icon(Icons.lock_outline, size: 20),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: count == 1
                      ? '1 unread private message'
                      : '$count unread private messages',
                  children: [
                    if (!StreamerScope.hidesDetails(context))
                      TextSpan(
                        text: ' from $from',
                        style: TextStyle(
                          color: palette.muted,
                          fontWeight: FontWeight.normal,
                        ),
                      ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.session,
    required this.entry,
    required this.focusNode,
    required this.onOpen,
    required this.onTick,
  });

  final Session session;
  final CatchUpEntry entry;
  final FocusNode focusNode;
  final VoidCallback onOpen;
  final VoidCallback onTick;

  /// Why it is here.
  (IconData, String) _reason(BuildContext context) {
    final more = entry.more == 0
        ? ''
        : ', and ${entry.more > 98 ? '99+' : entry.more} more';
    return switch (entry.kind) {
      CatchUpKind.mention => (Icons.alternate_email, 'Mentioned you'),
      CatchUpKind.reply => (Icons.reply, 'Replied to you$more'),
      CatchUpKind.thread => (
        Icons.forum_outlined,
        'In a thread you follow$more',
      ),
      CatchUpKind.poll => (
        Icons.poll_outlined,
        switch (entry.message.poll?.endsAt) {
          final end? when !entry.message.poll!.isOver =>
            'Open poll, ends ${dayText(end)}',
          _ => 'Poll that has ended',
        },
      ),
    };
  }

  static String _when(BuildContext context, DateTime time) {
    final now = DateTime.now();
    final clock = timeOf(context, time);
    if (DateUtils.isSameDay(time, now)) return clock;
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    return DateUtils.isSameDay(time, yesterday)
        ? 'Yesterday, $clock'
        : dayInWords(time);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final message = entry.message;
    final server = session.placeOf(message.channelId)?.server;
    final (icon, reason) = _reason(context);
    return Semantics(
      container: true,
      // Not merged, or a screen reader could not reach the buttons and links inside.
      explicitChildNodes: true,
      child: Material(
        color: palette.panel,
        borderRadius: palette.corners,
        child: InkWell(
          focusNode: focusNode,
          borderRadius: palette.corners,
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                PersonPicture(
                  id: message.authorId,
                  name: message.authorName,
                  size: palette.picture,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: palette.nameGap,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            message.authorName,
                            style:
                                (PeopleLook.of(context)?.name ??
                                        const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                        ))
                                    .copyWith(
                                      color: server == null
                                          ? null
                                          : palette.roleOnMain(
                                              session.nameColourOn(
                                                server,
                                                message.authorId,
                                              ),
                                            ),
                                    ),
                          ),
                          Text.rich(
                            TextSpan(
                              children: [
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 5),
                                    child: Icon(
                                      icon,
                                      size: 16,
                                      color: palette.warning,
                                    ),
                                  ),
                                ),
                                TextSpan(text: reason),
                              ],
                            ),
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.warning,
                            ),
                          ),
                          Text(
                            _when(context, message.createdAt),
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                      if (entry.kind == CatchUpKind.poll)
                        MessageBody(
                          text: message.words,
                          mentionName: (id) =>
                              session.nameOf(id, serverId: server?.id),
                          emoji: emojiOfMessage(session, message),
                        )
                      else
                        MessageContent(
                          session: session,
                          message: message,
                          serverId: server?.id,
                        ),
                    ],
                  ),
                ),
                IconButton.outlined(
                  tooltip: 'Seen',
                  onPressed: onTick,
                  icon: const Icon(Icons.check, size: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Stands where an entry was, so that a slip can be undone.
class _Ticked extends StatelessWidget {
  const _Ticked({required this.text, required this.onUndo});

  final String text;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          const Icon(Icons.check, size: 20),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 16, color: palette.muted),
            ),
          ),
          OutlinedButton(onPressed: onUndo, child: const Text('Undo')),
        ],
      ),
    );
  }
}

/// Says that nothing is left.
class _CaughtUp extends StatelessWidget {
  const _CaughtUp({required this.icon, required this.text, this.onUndo});

  final IconData icon;
  final String text;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          spacing: 12,
          children: [
            Icon(icon, size: 30),
            Text(
              'You are all caught up',
              textAlign: TextAlign.center,
              style: palette.heading(20),
            ),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: palette.muted),
            ),
            if (onUndo case final undo?)
              OutlinedButton(onPressed: undo, child: const Text('Undo')),
          ],
        ),
      ),
    );
  }
}
