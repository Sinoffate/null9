import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/activity_text.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../direct/new_chat.dart';
import '../keep_light/waiting.dart';
import '../permissions/names.dart';
import '../profiles/person_picture.dart';
import '../screens/channel_list.dart' show CountBadge, ListButton;
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../status/status_look.dart';
import '../theme/palette.dart';
import 'friend_actions.dart';
import 'friends.dart';

/// Leads to the friends, above the channels, with the number of requests that wait.
class FriendsRow extends StatelessWidget {
  const FriendsRow({
    super.key,
    required this.friends,
    required this.isOpen,
    required this.onTap,
  });

  final Friends friends;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: friends,
    builder: (context, _) {
      if (!friends.isKnown) return const SizedBox.shrink();
      final palette = context.palette;
      final waiting = friends.lists?.received.length ?? 0;
      final isBold = isOpen || waiting > 0;
      return ListButton(
        icon: Icons.group_outlined,
        text: 'Friends',
        label: [
          'Friends',
          if (waiting == 1)
            '1 request'
          else if (waiting > 1)
            '$waiting requests',
        ].join(', '),
        isBold: isBold,
        isSelected: isOpen,
        colour: isBold ? palette.listText : palette.listMuted,
        trailing: waiting > 0 ? CountBadge(waiting) : null,
        onTap: onTap,
      );
    },
  );
}

/// Chooses whom to ask.
Future<void> showAddFriends(BuildContext context, Session session) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AddFriends(session: session),
    );

class _AddFriends extends StatefulWidget {
  const _AddFriends({required this.session});

  final Session session;

  @override
  State<_AddFriends> createState() => _AddFriendsState();
}

class _AddFriendsState extends State<_AddFriends> {
  static const _most = 10;

  Set<String> _chosen = const {};
  bool _isBusy = false;

  Future<void> _ask() async {
    setState(() => _isBusy = true);
    final isDone = await askToBeFriends(context, widget.session, _chosen);
    if (!mounted) return;
    if (isDone) return Navigator.pop(context);
    setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final lists = session.friends?.lists ?? const FriendLists();
    return PeopleWindow(
      session: session,
      title: 'Add a friend',
      without: {
        for (final one in [...lists.friends, ...lists.received, ...lists.sent])
          one.id,
        ...?session.whisperChoices?.blocked,
      },
      chosen: _chosen,
      most: _most,
      onChanged: (chosen) => setState(() => _chosen = chosen),
      action: switch (_chosen.length) {
        0 => 'Ask',
        1 => 'Ask ${session.currentNameOf(_chosen.single) ?? 'Someone'}',
        final count => 'Ask ${peopleText(count)}',
      },
      onAction: _chosen.isEmpty || _isBusy ? null : _ask,
      below: [
        Text(
          'You can ask people who share a server with you. $aboutFriends',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    );
  }
}

/// Everyone's friends: requests first, then who is online, then the others.
class FriendsView extends StatefulWidget {
  const FriendsView({super.key, required this.session, required this.friends});

  final Session session;
  final Friends friends;

  @override
  State<FriendsView> createState() => _FriendsViewState();
}

class _FriendsViewState extends State<FriendsView> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  String _nameOf(Friend one) =>
      widget.session.currentNameOf(one.id) ?? one.displayName;

  /// Those who match what was typed, by name.
  List<Friend> _found(List<Friend> people) {
    final words = _words.text.trim().toLowerCase();
    return [
      for (final one in people)
        if (_nameOf(one).toLowerCase().contains(words) ||
            one.username.toLowerCase().contains(words))
          one,
    ]..sort(
      (a, b) => _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase()),
    );
  }

  Widget _friend(Friend one, {required bool isOnline}) {
    final session = widget.session;
    final palette = context.palette;
    final name = _nameOf(one);
    final status = session.statusAnywhere(one.id);
    final activity = session.activityAnywhere(one.id);
    final line = [
      if (status.line.isNotEmpty) status.line,
      if (activity != null) playing(activity),
    ].join(' · ');
    final direct = session.readyDirect;
    void message() => session.showChat(direct!.chatWith(one.id));
    return _FriendRow(
      key: ValueKey(one.id),
      picture: Opacity(
        opacity: isOnline ? 1 : 0.6,
        child: WithStatusSign(
          availability: status.availability,
          size: 34,
          back: palette.main,
          child: PersonPicture(id: one.id, name: name, size: 34),
        ),
      ),
      name: name,
      label: nameWithSign(name, status.availability),
      detail: line.isNotEmpty
          ? line
          : session.serversWith(one.id).isEmpty
          ? '@${one.username}, on none of your servers'
          : '@${one.username}',
      onTap: direct == null ? null : message,
      actions: [
        if (direct != null)
          IconButton(
            tooltip: 'Message $name',
            onPressed: message,
            icon: const Icon(Icons.mail_outline),
          ),
        MenuAnchor(
          menuChildren: [
            MenuRow(
              icon: Icons.person_remove_outlined,
              text: 'Remove friend',
              onPressed: () =>
                  unawaited(showRemoveFriend(context, session, one.id, name)),
            ),
            _block(one, name),
          ],
          builder: (_, menu, _) => IconButton(
            tooltip: 'Options for $name',
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.more_horiz),
          ),
        ),
      ],
    );
  }

  Widget _block(Friend one, String name) => MenuRow(
    icon: Icons.block,
    text: 'Block',
    onPressed: () => unawaited(
      showBlock(
        context,
        widget.session,
        DirectPerson(id: one.id, name: name, username: one.username),
      ),
    ),
  );

  Widget _request(Friend one, {required bool isMine}) {
    final session = widget.session;
    final name = _nameOf(one);
    final servers = session.serversWith(one.id);
    return _FriendRow(
      key: ValueKey(one.id),
      picture: PersonPicture(id: one.id, name: name, size: 34),
      name: name,
      // The name can be anything, and nobody else has the username.
      detail: [
        '@${one.username}',
        if (servers.isNotEmpty) 'on ${listed(servers)}',
      ].join(', '),
      actions: isMine
          ? [
              OutlinedButton(
                onPressed: () =>
                    tryDirect(context, () => widget.friends.remove(one.id)),
                child: Text(
                  'Take back',
                  semanticsLabel: 'Take back the request to $name',
                ),
              ),
            ]
          : [
              FilledButton(
                onPressed: () =>
                    tryDirect(context, () => widget.friends.add(one.id)),
                child: Text('Accept', semanticsLabel: 'Accept $name'),
              ),
              OutlinedButton(
                onPressed: () =>
                    tryDirect(context, () => widget.friends.remove(one.id)),
                child: Text(
                  'Delete',
                  semanticsLabel: 'Delete the request of $name',
                ),
              ),
              MenuAnchor(
                menuChildren: [_block(one, name)],
                builder: (_, menu, _) => IconButton(
                  tooltip: 'Options for $name',
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  icon: const Icon(Icons.more_horiz),
                ),
              ),
            ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session, widget.friends, _words]),
    builder: (context, _) {
      final FriendsView(:session, :friends) = widget;
      final lists = friends.lists;
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      if (lists == null) {
        return Padding(
          padding: context.palette.page(),
          child: switch (friends.problem) {
            final problem? => Align(
              alignment: AlignmentDirectional.topStart,
              child: Note(
                text: problem.message,
                isBelow: true,
                action: OutlinedButton(
                  onPressed: friends.load,
                  child: const Text('Try again'),
                ),
              ),
            ),
            null => const Center(child: WaitingRing()),
          },
        );
      }
      final received = _found(lists.received);
      final sent = _found(lists.sent);
      final found = _found(lists.friends);
      final online = [
        for (final one in found)
          if (session.isOnlineAnywhere(one.id)) one,
      ];
      final offline = [
        for (final one in found)
          if (!online.contains(one)) one,
      ];
      final isNobody =
          lists.friends.isEmpty && lists.received.isEmpty && lists.sent.isEmpty;
      return Material(
        type: MaterialType.transparency,
        child: ListView(
          padding: context.palette.page(),
          children: [
            if (!isNobody) ...[
              LabelledField(label: 'Find a friend', controller: _words),
              const SizedBox(height: 16),
            ],
            if (received.isNotEmpty) ...[
              PageHeading('Requests, ${received.length}', size: 18),
              const SizedBox(height: 4),
              Text(
                '$aboutFriends Nobody is told if you delete their request.',
                style: muted,
              ),
              for (final one in received) _request(one, isMine: false),
              const SizedBox(height: 20),
            ],
            if (online.isNotEmpty) ...[
              PageHeading('Online, ${online.length}', size: 18),
              for (final one in online) _friend(one, isOnline: true),
              const SizedBox(height: 20),
            ],
            if (offline.isNotEmpty) ...[
              PageHeading('Offline, ${offline.length}', size: 18),
              for (final one in offline) _friend(one, isOnline: false),
              const SizedBox(height: 20),
            ],
            if (sent.isNotEmpty) ...[
              PageHeading('You asked, ${sent.length}', size: 18),
              for (final one in sent) _request(one, isMine: true),
              const SizedBox(height: 20),
            ],
            if (isNobody)
              const Text(
                'You have no friends here yet. Ask someone who shares a server '
                'with you, and see here when they are online.',
                style: TextStyle(fontSize: 16),
              )
            else if (received.isEmpty && found.isEmpty && sent.isEmpty)
              Text(
                'Nobody is called that.',
                style: TextStyle(fontSize: 16, color: context.palette.muted),
              ),
          ],
        ),
      );
    },
  );
}

/// One person with what can be done. The buttons go below the name where there is little
/// room.
class _FriendRow extends StatelessWidget {
  const _FriendRow({
    super.key,
    required this.picture,
    required this.name,
    required this.detail,
    required this.actions,
    this.label,
    this.onTap,
  });

  final Widget picture;
  final String name;

  /// The name for screen readers, if they need more.
  final String? label;
  final String detail;
  final List<Widget> actions;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final person = MergeSemantics(
      child: Row(
        spacing: 12,
        children: [
          picture,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  semanticsLabel: label,
                  style: const TextStyle(fontSize: 16),
                ),
                StatusLine(
                  detail,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    // Words on a button take more room than its icon.
    final hasWords = actions.any((one) => one is ButtonStyleButton);
    return InkWell(
      onTap: onTap,
      borderRadius: palette.corners,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: LayoutBuilder(
          builder: (context, room) =>
              hasWords && (room.maxWidth < 480 || hasLargeText(context))
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    person,
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 46),
                      child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                    ),
                  ],
                )
              : Row(
                  spacing: 8,
                  children: [
                    Expanded(child: person),
                    ...actions,
                  ],
                ),
        ),
      ),
    );
  }
}
