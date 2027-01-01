import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/names.dart';
import '../state/session.dart';
import 'compare_codes.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// The only other person in [chat] if they are blocked. A group goes on, with their messages
/// folded.
DirectPerson? blockedIn(Session session, DirectChat chat) =>
    chat.isGroup ||
        chat.others.isEmpty ||
        !session.hasBlocked(chat.others.first.id)
    ? null
    : chat.others.first;

/// Whether the message box is there.
bool mayWriteIn(Session session, DirectChat chat) =>
    chat.state == DirectState.open &&
    chat.hold == null &&
    blockedIn(session, chat) == null;

/// What takes the place of the message box, or null while the person can write.
Widget? insteadOfWriting(
  BuildContext context,
  Session session,
  DirectChat chat, {
  required VoidCallback onGone,
}) {
  final name = nameOfChat(chat);
  if (chat.state == DirectState.request) {
    return _Request(session: session, chat: chat, onGone: onGone);
  }
  // First of all, because nothing else matters to someone who should not get through.
  if (blockedIn(session, chat) case final person?) {
    return DirectCard(
      icon: Icons.block,
      title: 'You blocked ${person.name}',
      text: 'Nothing from them arrives here.',
      actions: [
        OutlinedButton(
          onPressed: () => unawaited(
            tryDirect(
              context,
              () => session.setWhispersBlocked(person.id, blocked: false),
            ),
          ),
          child: const Text('Unblock'),
        ),
      ],
    );
  }
  return switch (chat.hold) {
    // A device in the wrong place is worse news than a conversation that has ended.
    final HoldOwnDevice hold => _OwnDevice(
      session: session,
      chat: chat,
      device: hold.device,
    ),
    final HoldNewDevice hold when chat.state == DirectState.open => _NewDevice(
      session: session,
      chat: chat,
      hold: hold,
    ),
    final HoldReturned hold when chat.state == DirectState.open => _Returned(
      session: session,
      chat: chat,
      hold: hold,
    ),
    HoldNotPrivate() => DirectCard(
      icon: Icons.warning_amber_rounded,
      title: 'This conversation is not private any more',
      text:
          'Its list of people and devices broke a rule, so Null9 sends nothing '
          'here. Look at who is in it before you go on.',
      isWarning: true,
      actions: [
        OutlinedButton(
          onPressed: () => unawaited(tryDirect(context, chat.goOn)),
          child: const Text('Go on here'),
        ),
        if (session.readyDirect case final direct?
            when chat.isGroup && chat.others.isNotEmpty)
          FilledButton(
            onPressed: () => session.showChat(
              direct.newGroup({
                for (final person in chat.others) person.id,
              }, name: chat.name),
            ),
            child: const Text('Start a new one'),
          ),
      ],
    ),
    HoldThreeWaiting() when chat.state == DirectState.open => DirectCard(
      icon: Icons.hourglass_empty,
      title: '$name has three messages from you already',
      text: 'You can write more once they answer.',
    ),
    null when chat.state == DirectState.open => null,
    // One for all reasons, so that it tells nothing about any of them.
    _ => DirectCard(
      icon: Icons.info_outline,
      title: "You can't write to $name now",
      text: 'People choose who may write to them.',
    ),
  };
}

class _NewDevice extends StatelessWidget {
  const _NewDevice({
    required this.session,
    required this.chat,
    required this.hold,
  });

  final Session session;
  final DirectChat chat;
  final HoldNewDevice hold;

  @override
  Widget build(BuildContext context) {
    final names = {
      for (final device in hold.devices)
        session.nameInChat(chat, device.userId),
    };
    final who = listed(names);
    return DirectCard(
      icon: Icons.warning_amber_rounded,
      isWarning: true,
      title: chat.isGroup
          ? 'Nobody confirmed a new device of $who'
          : 'Nobody confirmed this new device',
      text: [
        "It says that it is $who's, but it could be someone else.",
        if (!hold.maySendAnyway)
          'You compared codes with them before, so only comparing codes again '
              'helps.',
        'Nothing is sent until you decide.',
      ].join(' '),
      actions: [
        FilledButton(
          onPressed: hold.devices.isEmpty
              ? null
              : () => unawaited(
                  compareCodes(context, session, chat, hold.devices.first),
                ),
          child: const Text('Compare codes'),
        ),
        if (hold.maySendAnyway)
          OutlinedButton(
            onPressed: () =>
                unawaited(tryDirect(context, () => chat.sendAnyway(hold))),
            child: const Text('Send anyway'),
          ),
      ],
    );
  }
}

class _Returned extends StatelessWidget {
  const _Returned({
    required this.session,
    required this.chat,
    required this.hold,
  });

  final Session session;
  final DirectChat chat;
  final HoldReturned hold;

  @override
  Widget build(BuildContext context) {
    final who = listed({for (final person in hold.people) person.name});
    final isOne = hold.people.length == 1;
    final mayTakeOut = chat.runBy == session.account.id;
    final runner = chat.others.where((one) => one.id == chat.runBy).firstOrNull;
    return DirectCard(
      icon: Icons.warning_amber_rounded,
      isWarning: true,
      title: '$who ${isOne ? 'is' : 'are'} in this group again',
      text: [
        '${isOne ? 'They' : 'All of them'} had left or were taken out, and Null9 '
            "can't tell whether someone added them again.",
        if (!mayTakeOut && runner != null && !hold.people.contains(runner))
          '${runner.name} can take them out.',
        'Nothing is sent until you decide.',
      ].join(' '),
      actions: [
        OutlinedButton(
          onPressed: () =>
              unawaited(tryDirect(context, () => chat.letStay(hold))),
          child: Text(isOne ? 'Let them stay' : 'Let all of them stay'),
        ),
        if (mayTakeOut)
          for (final person in hold.people)
            FilledButton(
              style: harmful(context),
              onPressed: () =>
                  unawaited(tryDirect(context, () => chat.takeOut(person.id))),
              child: Text('Take ${person.name} out'),
            ),
      ],
    );
  }
}

class _OwnDevice extends StatelessWidget {
  const _OwnDevice({
    required this.session,
    required this.chat,
    required this.device,
  });

  final Session session;
  final DirectChat chat;
  final DirectDevice device;

  @override
  Widget build(BuildContext context) => DirectCard(
    icon: Icons.warning_amber_rounded,
    isWarning: true,
    title: "A device that you don't know can read this conversation",
    text: [
      'It is in here under your name',
      if (device.name.isNotEmpty) ', as “${device.name}”',
      '. Nothing is sent from here until you decide.',
    ].join(),
    actions: [
      OutlinedButton(
        onPressed: () =>
            unawaited(compareCodes(context, session, chat, device)),
        child: const Text('Compare codes'),
      ),
      FilledButton(
        style: harmful(context),
        onPressed: () =>
            unawaited(tryDirect(context, () => chat.removeUnknown(device))),
        child: const Text('Remove it'),
      ),
    ],
  );
}

/// Someone new wrote. They learn nothing of what the person does here.
class _Request extends StatelessWidget {
  const _Request({
    required this.session,
    required this.chat,
    required this.onGone,
  });

  final Session session;
  final DirectChat chat;
  final VoidCallback onGone;

  /// Whoever added the person to the group, or who wrote.
  DirectPerson? get _from {
    if (!chat.isGroup) return chat.others.firstOrNull;
    for (final entry in chat.entries) {
      if (entry
          case DirectNews(kind: DirectNewsKind.added, :final by, :final about)
          when about.contains(session.account.id)) {
        return chat.others.where((one) => one.id == by).firstOrNull;
      }
    }
    return chat.others.where((one) => one.id == chat.runBy).firstOrNull;
  }

  Future<void> _decline(BuildContext context) async {
    if (await tryDirect(context, chat.decline)) onGone();
  }

  Future<void> _block(BuildContext context, DirectPerson person) async {
    if (!await showBlock(context, session, person)) return;
    if (context.mounted) await _decline(context);
  }

  @override
  Widget build(BuildContext context) {
    final from = _from;
    final name = from?.name ?? 'Someone';
    final servers = from == null
        ? const <String>[]
        : session.serversWith(from.id);
    return DirectCard(
      title: chat.isGroup
          ? '$name added you to a group'
          : '$name wants to write to you',
      text: [
        if (from != null)
          [
            '@${from.username}',
            if (servers.isNotEmpty) ', also on ${listed(servers)}',
            '.',
          ].join(),
        if (chat.isGroup)
          'In it: ${listed([for (final person in chat.others) person.name])}.',
        '$name is not told what you do here.',
      ].join(' '),
      before: from == null
          ? null
          : OutlinedButton(
              onPressed: () => unawaited(_block(context, from)),
              child: const Text('Block'),
            ),
      actions: [
        OutlinedButton(
          onPressed: () => unawaited(_decline(context)),
          child: const Text('Delete'),
        ),
        FilledButton(
          onPressed: () => unawaited(tryDirect(context, chat.accept)),
          child: const Text('Accept'),
        ),
      ],
    );
  }
}
