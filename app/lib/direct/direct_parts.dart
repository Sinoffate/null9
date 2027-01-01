import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_words.dart';

extension DirectSession on Session {
  /// Private conversations, once this device can have them.
  DirectMessages? get readyDirect => switch (direct) {
    final direct? when direct.access == DirectAccess.ready => direct,
    _ => null,
  };

  /// Whether the person blocked [userId], for messages, calls, pokes and whispers.
  bool hasBlocked(String userId) =>
      whisperChoices?.blocked.contains(userId) ?? false;

  /// The name of someone in [chat], also for the person themselves.
  String nameInChat(DirectChat chat, String userId) => userId == account.id
      ? account.displayName
      : nameIn(chat, userId, currentNameOf);
}

/// Does [action], and says so if it did not work. Answers whether it did.
Future<bool> tryDirect(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    return true;
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return false;
  }
}

/// Asks before something that can't be taken back. Answers whether the person did it.
Future<bool> askThenDo(
  BuildContext context,
  Session session, {
  required String title,
  required List<Widget> children,
  required String action,
  required Future<void> Function() onAction,
  String cancel = 'Cancel',
  bool isHarmful = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        session: session,
        title: title,
        action: action,
        cancel: cancel,
        isHarmful: isHarmful,
        onAction: onAction,
        children: children,
      ),
    ) ??
    false;

/// The picture of the other person, or a sign for a group.
class ChatPicture extends StatelessWidget {
  const ChatPicture(
    this.chat, {
    super.key,
    this.size = 22,
    this.isInList = false,
  });

  final DirectChat chat;
  final double size;

  /// Whether it stands on the list of channels, which has colours of its own.
  final bool isInList;

  @override
  Widget build(BuildContext context) => switch (chat.others.firstOrNull) {
    final person? when !chat.isGroup => PersonPicture(
      id: person.id,
      name: person.name,
      size: size,
    ),
    _ => SizedBox(
      width: size,
      child: Icon(
        Icons.people_outline,
        size: size * 0.86,
        color: isInList ? context.palette.listMuted : null,
      ),
    ),
  };
}

/// A framed part of a conversation with an icon, a title, words and buttons.
class DirectCard extends StatelessWidget {
  const DirectCard({
    super.key,
    this.icon,
    required this.title,
    this.text = '',
    this.content,
    this.actions = const [],
    this.before,
    this.isWarning = false,
    this.isRead = true,
  });

  final IconData? icon;
  final String title;
  final String text;

  /// Stands below [text].
  final Widget? content;
  final List<Widget> actions;

  /// A button that stands apart from [actions].
  final Widget? before;
  final bool isWarning;

  /// Whether a screen reader reads it when it shows up.
  final bool isRead;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: isRead,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: isWarning ? palette.danger : palette.line),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (icon case final icon?)
              Icon(icon, size: 22, color: isWarning ? palette.danger : null),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (text.isNotEmpty)
                    Text(
                      text,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        color: palette.muted,
                      ),
                    ),
                  ?content,
                  if (actions.isNotEmpty || before != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        alignment: before == null
                            ? WrapAlignment.start
                            : WrapAlignment.spaceBetween,
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          ?before,
                          Wrap(spacing: 10, runSpacing: 10, children: actions),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// For a button that does harm.
ButtonStyle harmful(BuildContext context) => FilledButton.styleFrom(
  backgroundColor: context.palette.leave,
  foregroundColor: context.palette.onLeave,
);

/// Asks first, and says what blocking does. Answers whether they are blocked now.
Future<bool> showBlock(
  BuildContext context,
  Session session,
  DirectPerson who,
) {
  Widget line(IconData icon, String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Icon(icon, size: 20),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
    ],
  );
  final name = who.name;
  return askThenDo(
    context,
    session,
    title: 'Block $name?',
    action: 'Block',
    onAction: () => session.setWhispersBlocked(who.id, blocked: true),
    children: [
      line(
        Icons.close,
        "$name can't write to you, whisper to you or poke you.",
      ),
      line(Icons.visibility_off_outlined, '$name is not told.'),
      line(
        Icons.info_outline,
        'In channels and voice you still see and hear each other. In groups you '
        'are both in, their messages are folded, and they can still read yours.',
      ),
    ],
  );
}

/// The entries of a menu about [userId] that lead to a private conversation, or end them.
/// Empty for the person themselves, and where there are none.
List<Widget> directActions(
  BuildContext context,
  Session session,
  String userId,
  String name, {
  String username = '',
}) {
  final direct = session.readyDirect;
  if (direct == null || userId == session.account.id) return const [];
  final isBlocked = session.hasBlocked(userId);
  return [
    MenuRow(
      icon: Icons.mail_outline,
      text: 'Message',
      onPressed: () => session.showChat(direct.chatWith(userId)),
    ),
    MenuRow(
      icon: Icons.block,
      text: isBlocked ? 'Unblock' : 'Block',
      onPressed: () => unawaited(
        isBlocked
            ? tryDirect(
                context,
                () => session.setWhispersBlocked(userId, blocked: false),
              )
            : showBlock(
                context,
                session,
                DirectPerson(id: userId, name: name, username: username),
              ),
      ),
    ),
  ];
}
