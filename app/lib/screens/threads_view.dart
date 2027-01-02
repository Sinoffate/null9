import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'message_tile.dart';
import 'parts.dart';

/// The threads that the person follows on the server on screen.
class ThreadsView extends StatefulWidget {
  const ThreadsView({super.key, required this.session, required this.onOpen});

  final Session session;
  final void Function(Message root) onOpen;

  @override
  State<ThreadsView> createState() => _ThreadsViewState();
}

class _ThreadsViewState extends State<ThreadsView> {
  /// The first page as it was when [_older] was loaded.
  List<FollowedThread>? _first;
  List<FollowedThread> _older = const [];
  bool _hasMore = true;
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  Future<void> _attempt(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _loadOlder(List<FollowedThread> shown) => _attempt(() async {
    final first = _session.followedThreads;
    final page = await _session.api.threads(
      _session.serverId!,
      before: shown.last.lastSeq,
    );
    if (first != _session.followedThreads) return;
    _older = [..._older, ...page.threads];
    _hasMore = page.hasMore;
  });

  Widget _row(FollowedThread thread) {
    final root = thread.root;
    final palette = context.palette;
    final channel = _session.server?.channels
        .where((channel) => channel.id == root.channelId)
        .firstOrNull;
    final fresh = [
      if (thread.mentions > 0)
        thread.mentions == 1 ? '1 mention' : '${thread.mentions} mentions',
      if (thread.unread > 0)
        thread.unread > 99 ? '99+ unread' : '${thread.unread} unread',
    ].join(', ');
    return OpenableMessage(
      onTap: () => widget.onOpen(root),
      child: MessageFrame(
        authorId: root.authorId,
        name: root.authorId == _session.account.id ? 'You' : root.authorName,
        nameColour: palette.roleOnMain(
          _session.colourRoleOf(root.authorId)?.color,
        ),
        isServer: root.kind == MessageKind.celebration && _session.triesLater,
        news: _session.showsGameNews && !root.isDeleted ? root.news : null,
        time: root.createdAt,
        detail: 'in ${channel?.name ?? 'a channel that is gone'}',
        trailing: IconButton(
          tooltip: 'Stop following',
          color: palette.muted,
          onPressed: _isBusy
              ? null
              : () => _attempt(() => _session.follow(root, isFollowing: false)),
          icon: const Icon(Icons.notifications_off_outlined),
        ),
        children: [
          if (root.isDeleted)
            Text(
              'This message was deleted.',
              style: TextStyle(fontSize: 16, color: palette.muted),
            )
          else
            MessageContent(session: _session, message: root),
          Text.rich(
            TextSpan(
              text: repliesText(root.replyCount),
              children: [
                if (fresh.isNotEmpty)
                  TextSpan(
                    text: '  $fresh',
                    style: TextStyle(
                      color: palette.warning,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final first = _session.followedThreads;
    if (first != _first) {
      _first = first;
      // The pages after it may have moved.
      _older = const [];
      _hasMore = true;
    }
    if (first == null) return const Center(child: Text('Loading threads…'));
    final all = [...first, ..._older];
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            'You follow a thread once you start it, reply in it or are '
            'mentioned in it. It shows up here then.',
            style: TextStyle(fontSize: 16, color: context.palette.muted),
          ),
        ),
      );
    }
    return ListView(
      padding: context.palette.page(),
      children: [
        for (final thread in all) _row(thread),
        if (_problem case final problem?) Note(text: problem),
        // The server sends 50 at a time.
        if (_hasMore && all.length >= 50)
          OutlinedButton(
            onPressed: _isBusy ? null : () => _loadOlder(all),
            child: const Text('Show older'),
          ),
      ],
    );
  }
}
