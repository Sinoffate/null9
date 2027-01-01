import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'chat_view.dart';
import 'compare_codes.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';
import 'new_chat.dart';

/// Who can read a conversation, with every device, and what can be done about it.
class ChatDetails extends StatelessWidget {
  const ChatDetails({
    super.key,
    required this.session,
    required this.chat,
    required this.onFiles,
    required this.onGone,
  });

  final Session session;
  final DirectChat chat;
  final VoidCallback onFiles;
  final VoidCallback onGone;

  bool get _isOpen => chat.state == DirectState.open;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, height: 1.45, color: palette.muted);
    final me = session.account;
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: [
          _person(
            context,
            DirectPerson(
              id: me.id,
              name: me.displayName,
              username: me.username,
            ),
          ),
          for (final person in chat.others) _person(context, person),
          const Divider(height: 20),
          // Nothing of a request shows before the person accepts it.
          if (chat.state != DirectState.request)
            MenuRow(
              overflowAxis: Axis.vertical,
              icon: Icons.folder_outlined,
              text: 'Files',
              onPressed: onFiles,
            ),
          if (chat.isGroup && _isOpen) ...[
            MenuRow(
              overflowAxis: Axis.vertical,
              icon: Icons.add,
              text: 'Add someone',
              onPressed: chat.others.length + 1 >= mostInGroup
                  ? null
                  : () => unawaited(showAddPeople(context, session, chat)),
            ),
            MenuRow(
              overflowAxis: Axis.vertical,
              icon: Icons.edit_outlined,
              text: 'Rename the group',
              onPressed: () => unawaited(
                askName(
                  context,
                  session,
                  title: 'Rename the group',
                  label: 'Name of the group',
                  action: 'Save',
                  initial: chat.name,
                  longest: longestGroupName,
                  onName: chat.rename,
                ),
              ),
            ),
          ],
          MenuItemButton(
            overflowAxis: Axis.vertical,
            leadingIcon: Icon(
              chat.notifies
                  ? Icons.notifications_outlined
                  : Icons.notifications_off_outlined,
            ),
            trailingIcon: Text(chat.notifies ? 'All' : 'Off', style: muted),
            onPressed: () => unawaited(
              tryDirect(context, () => chat.setNotifies(!chat.notifies)),
            ),
            child: const Text('Notifications'),
          ),
          MenuRow(
            overflowAxis: Axis.vertical,
            icon: Icons.delete_outline,
            text: 'Empty it on this device',
            onPressed: () => unawaited(_empty(context)),
          ),
          if (chat.isGroup && _isOpen)
            MenuRow(
              overflowAxis: Axis.vertical,
              icon: Icons.logout,
              text: 'Leave the group',
              isHarmful: true,
              onPressed: () => unawaited(_leave(context)),
            )
          else if (!chat.isGroup && chat.others.isNotEmpty)
            MenuRow(
              overflowAxis: Axis.vertical,
              icon: Icons.block,
              text: session.hasBlocked(chat.others.first.id)
                  ? 'Unblock ${chat.others.first.name}'
                  : 'Block ${chat.others.first.name}',
              isHarmful: !session.hasBlocked(chat.others.first.id),
              onPressed: () => unawaited(_block(context, chat.others.first)),
            ),
          const SizedBox(height: 12),
          Text(
            'Everyone who can read this ${chat.isGroup ? 'group' : 'conversation'} '
            'is in this list. Your app checks that, not the server.',
            style: muted,
          ),
          const SizedBox(height: 10),
          Text(
            'The server knows who is in this conversation and when someone writes, '
            'but not what.',
            style: muted,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () =>
                  unawaited(showWhoCanRead(context, session, chat)),
              child: const Text('More'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _person(BuildContext context, DirectPerson person) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final isMe = person.id == session.account.id;
    final devices = [
      for (final device in chat.devices)
        if (device.userId == person.id) device,
    ];
    return Padding(
      key: ValueKey(person.id),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          PersonPicture(
            id: person.id,
            name: person.name,
            size: 32,
            opensProfile: true,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  isMe ? '${person.name} (you)' : person.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (chat.isGroup && chat.runBy == person.id)
                  Text('made this group', style: small),
                if (devices.isEmpty && chat.id != null)
                  Text('no device that can read this', style: small)
                else if (isMe)
                  Text(
                    devices.length == 1
                        ? '1 device'
                        : '${devices.length} devices',
                    style: small,
                  )
                else
                  for (final (index, device) in devices.indexed)
                    _device(
                      context,
                      device,
                      number: devices.length == 1 ? null : index + 1,
                    ),
              ],
            ),
          ),
          if (!isMe && chat.isGroup) _menu(context, person),
        ],
      ),
    );
  }

  Widget _device(BuildContext context, DirectDevice device, {int? number}) {
    final palette = context.palette;
    final isUnknown =
        device.trust == DirectTrust.nobody ||
        device.trust == DirectTrust.returned;
    final colour = isUnknown ? palette.danger : palette.muted;
    return Row(
      spacing: 6,
      children: [
        Icon(
          switch (device.trust) {
            DirectTrust.verified => Icons.verified_user_outlined,
            DirectTrust.nobody ||
            DirectTrust.returned => Icons.warning_amber_rounded,
            _ => Icons.devices_outlined,
          },
          size: 16,
          color: colour,
        ),
        Expanded(
          child: Wrap(
            spacing: 6,
            children: [
              if (number != null)
                Text(
                  'Device $number',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              Text(
                trustText(device.trust),
                style: TextStyle(fontSize: 14, color: colour),
              ),
            ],
          ),
        ),
        if (device.trust != DirectTrust.verified)
          IconButton(
            tooltip: 'Compare codes with this device',
            style: Theme.of(context).platform == TargetPlatform.android
                ? null
                : flatIconButton,
            color: palette.muted,
            onPressed: () =>
                unawaited(compareCodes(context, session, chat, device)),
            icon: const Icon(Icons.shield_outlined, size: 18),
          ),
      ],
    );
  }

  Widget _menu(BuildContext context, DirectPerson person) {
    final items = menuGroups([
      directActions(
        context,
        session,
        person.id,
        person.name,
        username: person.username,
      ),
      [
        if (_isOpen && chat.runBy == session.account.id)
          MenuRow(
            icon: Icons.person_remove_outlined,
            text: 'Take out of the group',
            isHarmful: true,
            onPressed: () => unawaited(_takeOut(context, person)),
          ),
      ],
    ]);
    return MenuAnchor(
      menuChildren: items,
      builder: (context, menu, _) => IconButton(
        tooltip: 'Options for ${person.name}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }

  static const _text = TextStyle(fontSize: 16, height: 1.5);

  Future<void> _takeOut(BuildContext context, DirectPerson person) => askThenDo(
    context,
    session,
    title: 'Take ${person.name} out of the group?',
    action: 'Take out',
    onAction: () => chat.takeOut(person.id),
    children: [
      Text(
        '${person.name} keeps what they already have, and gets nothing new. '
        'Everyone in the group sees that you did this.',
        style: _text,
      ),
    ],
  );

  Future<void> _empty(BuildContext context) => askThenDo(
    context,
    session,
    title: 'Empty it on this device?',
    action: 'Empty it',
    onAction: chat.emptyHere,
    children: [
      Text(
        [
          'Every message and file here goes from this device, and nobody can '
              'bring them back.',
          if (chat.isGroup)
            'The others keep theirs.'
          else if (chat.others.isNotEmpty)
            '${chat.others.first.name} keeps theirs.',
        ].join(' '),
        style: _text,
      ),
    ],
  );

  Future<void> _block(BuildContext context, DirectPerson person) async {
    if (!session.hasBlocked(person.id)) {
      await showBlock(context, session, person);
      return;
    }
    await tryDirect(
      context,
      () => session.setWhispersBlocked(person.id, blocked: false),
    );
  }

  Future<void> _leave(BuildContext context) async {
    var keeps = false;
    final hasLeft = await askThenDo(
      context,
      session,
      title: 'Leave the group?',
      action: 'Leave',
      onAction: () => chat.leave(keepsMessages: keeps),
      children: [
        const Text(
          'You get nothing new from it, and the others see that you left. Someone '
          'in it can add you again.',
          style: _text,
        ),
        StatefulBuilder(
          builder: (context, setState) => Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Keep the messages on this device'),
              value: keeps,
              onChanged: (value) => setState(() => keeps = value!),
            ),
          ),
        ),
      ],
    );
    if (hasLeft && !keeps) onGone();
  }
}
