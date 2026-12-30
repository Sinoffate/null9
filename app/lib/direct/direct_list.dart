import 'package:material_ui/material_ui.dart';

import '../screens/channel_list.dart' show CountBadge, ListButton;
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// Private conversations above the channels: the open one, those with something unread and
/// the last ones used.
class DirectSection extends StatelessWidget {
  const DirectSection({
    super.key,
    required this.session,
    required this.settings,
    required this.direct,
    required this.open,
    required this.isAllOpen,
    required this.onChat,
    required this.onAll,
    required this.onNew,
  });

  static const _folded = 'direct.folded';
  static const _recent = 3;

  final Session session;
  final Settings settings;
  final DirectMessages direct;

  /// The conversation on screen.
  final DirectChat? open;

  /// Whether all of them are on screen, or what this device still needs.
  final bool isAllOpen;
  final void Function(DirectChat chat) onChat;
  final VoidCallback onAll;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([direct, open]),
    builder: (context, _) => Column(
      key: const ValueKey('direct'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _rows(context),
    ),
  );

  List<Widget> _rows(BuildContext context) {
    final palette = context.palette;
    final access = direct.access;
    Widget only(IconData icon, String text) => ListButton(
      icon: icon,
      text: text,
      isSelected: isAllOpen,
      isBold: isAllOpen,
      colour: isAllOpen ? palette.listText : palette.listMuted,
      onTap: onAll,
    );
    switch (access) {
      case DirectAccess.loading || DirectAccess.notOnServer:
        return const [];
      case DirectAccess.noKeyStore:
        return [
          _heading(context, unread: 0, isFolded: false),
          only(Icons.info_outline, 'What is missing'),
        ];
      case DirectAccess.notApproved:
        return [
          _heading(context, unread: 0, isFolded: false),
          only(Icons.add_moderator_outlined, 'Add this device'),
        ];
      case DirectAccess.waiting:
        return [
          _heading(context, unread: 0, isFolded: false),
          only(Icons.hourglass_empty, 'Waiting for your other device'),
        ];
      case DirectAccess.ready:
    }
    final isFolded = settings.choice<bool>(_folded) ?? false;
    final requests = [
      for (final chat in direct.chats)
        if (chat.state == DirectState.request) chat,
    ];
    final known = [
      // One that was just started is in no list yet.
      if (open case final open?
          when open.state != DirectState.request &&
              !direct.chats.contains(open))
        open,
      for (final chat in direct.chats)
        if (chat.state != DirectState.request) chat,
    ];
    final unread = known.fold(requests.length, (sum, one) => sum + one.unread);
    return [
      _heading(context, unread: unread, isFolded: isFolded),
      if (!isFolded) ...[
        for (final (index, chat) in known.indexed)
          if (index < _recent || chat.unread > 0 || chat == open)
            _row(context, chat),
        // The name of someone new could be anything, so it waits on the page.
        if (requests.isNotEmpty)
          ListButton(
            icon: Icons.mark_email_unread_outlined,
            text: 'Requests',
            label: 'Requests, ${requests.length} waiting',
            colour: palette.listText,
            isBold: true,
            trailing: CountBadge(requests.length),
            onTap: onAll,
          ),
        only(Icons.chevron_right, 'All conversations'),
      ],
    ];
  }

  Widget _row(BuildContext context, DirectChat chat) {
    final palette = context.palette;
    final isOpen = chat == open;
    final name = nameOfChat(chat);
    final isBold = isOpen || chat.unread > 0;
    return ListButton(
      key: ValueKey(chat.key),
      leading: ChatPicture(chat, isInList: true),
      text: name,
      label: [name, if (chat.unread > 0) '${chat.unread} unread'].join(', '),
      isBold: isBold,
      isSelected: isOpen,
      colour: isBold ? palette.listText : palette.listMuted,
      trailing: chat.unread > 0 ? CountBadge(chat.unread) : null,
      menu: [
        [
          if (chat.unread > 0)
            MenuAction(
              Icons.done_all,
              'Mark as read',
              chat.markRead,
              spoken: 'Mark $name as read',
            ),
          MenuAction(
            chat.notifies
                ? Icons.notifications_off_outlined
                : Icons.notifications_outlined,
            chat.notifies ? 'Turn notifications off' : 'Turn notifications on',
            () => tryDirect(context, () => chat.setNotifies(!chat.notifies)),
            spoken:
                'Turn notifications of $name ${chat.notifies ? 'off' : 'on'}',
          ),
        ],
      ],
      onTap: () => onChat(chat),
    );
  }

  Widget _heading(
    BuildContext context, {
    required int unread,
    required bool isFolded,
  }) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final isReady = direct.access == DirectAccess.ready;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            button: isReady,
            expanded: isReady ? !isFolded : null,
            label: [
              'Direct messages',
              if (isFolded && unread > 0) '$unread unread',
            ].join(', '),
            excludeSemantics: true,
            child: InkWell(
              borderRadius: palette.corners,
              onTap: isReady
                  ? () => settings.setChoice(_folded, isFolded ? null : true)
                  : null,
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, palette.headingTop, 12, 4),
                child: Row(
                  spacing: 4,
                  children: [
                    Flexible(
                      child: Text(
                        'Direct messages',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.listMuted,
                        ),
                      ),
                    ),
                    if (isFolded) ...[
                      Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: palette.listMuted,
                      ),
                      const Spacer(),
                      if (unread > 0) CountBadge(unread),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (isReady)
          Padding(
            padding: EdgeInsets.only(top: palette.headingTop - 6),
            child: IconButton(
              tooltip: 'New conversation',
              color: palette.listText,
              style: isTouch ? null : flatIconButton,
              onPressed: onNew,
              icon: const Icon(Icons.add, size: 20),
            ),
          ),
      ],
    );
  }
}

/// Every conversation, with a search by name, and the requests above them.
class AllChats extends StatefulWidget {
  const AllChats({
    super.key,
    required this.session,
    required this.direct,
    required this.onChat,
    required this.onNew,
  });

  final Session session;
  final DirectMessages direct;
  final void Function(DirectChat chat) onChat;
  final VoidCallback onNew;

  @override
  State<AllChats> createState() => _AllChatsState();
}

class _AllChatsState extends State<AllChats> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  bool _matches(DirectChat chat) {
    final words = _words.text.trim().toLowerCase();
    return [
      nameOfChat(chat),
      for (final person in chat.others) ...[person.name, person.username],
    ].any((name) => name.toLowerCase().contains(words));
  }

  Widget _row(DirectChat chat) {
    final palette = context.palette;
    final name = nameOfChat(chat);
    final when = switch (chat.lastAt) {
      final at? => MaterialLocalizations.of(context).formatMediumDate(at),
      null => '',
    };
    return MergeSemantics(
      key: ValueKey(chat.key),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(borderRadius: palette.corners),
        leading: ChatPicture(chat, size: 34),
        title: Text(
          name,
          style: TextStyle(
            fontSize: 16,
            fontWeight: chat.unread > 0 ? FontWeight.bold : null,
          ),
        ),
        subtitle: when.isEmpty
            ? null
            : Text(when, style: TextStyle(fontSize: 14, color: palette.muted)),
        trailing: chat.unread > 0
            ? Semantics(
                label: '${chat.unread} unread',
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [CountBadge(chat.unread)],
                ),
              )
            : null,
        onTap: () => widget.onChat(chat),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.direct, _words]),
    builder: (context, _) {
      final found = widget.direct.chats.where(_matches);
      final requests = [
        for (final chat in found)
          if (chat.state == DirectState.request) chat,
      ];
      final known = [
        for (final chat in found)
          if (chat.state != DirectState.request) chat,
      ];
      return Material(
        type: MaterialType.transparency,
        child: ListView(
          padding: context.palette.page(),
          children: [
            LabelledField(label: 'Find a conversation', controller: _words),
            const SizedBox(height: 16),
            if (requests.isNotEmpty) ...[
              const PageHeading('Requests', size: 18),
              const SizedBox(height: 4),
              Text(
                'They are not told whether you looked.',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
              for (final chat in requests) _row(chat),
              const SizedBox(height: 20),
            ],
            if (requests.isNotEmpty && known.isNotEmpty)
              const PageHeading('Conversations', size: 18),
            for (final chat in known) _row(chat),
            if (requests.isEmpty && known.isEmpty)
              Text(
                _words.text.trim().isEmpty
                    ? 'You have no conversations yet.'
                    : 'Nobody is called that.',
                style: TextStyle(fontSize: 16, color: context.palette.muted),
              ),
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: widget.onNew,
                child: const Text('Start a conversation'),
              ),
            ),
          ],
        ),
      );
    },
  );
}
