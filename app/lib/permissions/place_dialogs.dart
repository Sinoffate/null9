import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/channel_settings.dart';
import '../screens/menu_parts.dart';
import '../screens/temporary_channel.dart';
import '../state/session.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';

/// Asks for the name of a new group. Answers with its place, once it is there and the
/// person can see it.
Future<Place?> makeGroup(BuildContext context, Session session) async {
  String? groupId;
  await askName(
    context,
    session,
    title: 'Make a channel group',
    label: 'Group name',
    action: 'Make group',
    onName: (name) async {
      groupId = await session.api.permissions.createGroup(
        session.serverId!,
        name,
      );
      await session.reload();
    },
  );
  final place = groupId == null ? null : Place.group(groupId!);
  return session.nameOfPlace(place ?? const Place.group('')) == null
      ? null
      : place;
}

/// Following shows who can get in, so it takes more than moving the channel.
bool mayFollow(Channel channel, Group group) =>
    channel.may('change_channel_permissions') &&
    channel.may('manage_channels') &&
    group.permissions.containsAll(const {'view_channel', 'manage_channels'});

/// Asks where to move [channel], and says who that affects before it is saved. Answers
/// with what was done.
Future<ChannelChange?> moveToGroup(
  BuildContext context,
  Session session,
  Channel channel,
) async {
  final change = await showDialog<ChannelChange>(
    context: context,
    builder: (_) => _MoveDialog(session: session, channel: channel),
  );
  if (change == null || !context.mounted) return null;
  final api = session.api.permissions;
  final group = session.groupOf(change.groupId)?.name;
  final isSaved = await confirmChange(
    context,
    session,
    title: group == null
        ? 'Take ${channel.name} out of its group?'
        : 'Move ${channel.name} to $group?',
    attempt: () => api.tryChannel(channel.id, change),
    save: (check) => api.saveChannel(channel.id, change, check: check),
  );
  if (!isSaved) return null;
  await session.reload();
  return change;
}

/// True once [place] is deleted.
Future<bool> deletePlace(BuildContext context, Session session, Place place) {
  final serverId = session.serverId!;
  return askFirst(
    context,
    session,
    title: 'Delete ${session.nameOfPlace(place)}?',
    text: place.isGroup
        ? 'Its channels stay, with the permissions they have now.'
        : 'Everything in it is deleted for everyone. This cannot be undone.',
    action: place.isGroup ? 'Delete group' : 'Delete channel',
    onAction: () async {
      final api = session.api.permissions;
      await (place.isGroup
          ? api.deleteGroup(serverId, place.id)
          : api.deleteChannel(place.id));
      await session.reload();
    },
  );
}

/// Changing, moving and deleting a channel or group.
class PlaceMenu extends StatelessWidget {
  const PlaceMenu({super.key, required this.session, required this.place});

  final Session session;
  final Place place;

  Future<void> _rename(BuildContext context) async {
    await askName(
      context,
      session,
      title: 'Rename this group',
      label: 'Group name',
      action: 'Save',
      initial: session.nameOfPlace(place) ?? '',
      onName: (name) async {
        await session.api.permissions.renameGroup(
          session.serverId!,
          place.id,
          name,
        );
        await session.reload();
      },
    );
  }

  Future<void> _delete(BuildContext context) async {
    final open = ServerNavigation.of(context);
    if (await deletePlace(context, session, place)) open(const ChannelsPlace());
  }

  @override
  Widget build(BuildContext context) {
    final name = session.nameOfPlace(place);
    if (name == null) return const SizedBox.shrink();
    final channel = session.channelOf(place.id);
    final held = session.heldIn(place);
    final mayArrange = held.contains('arrange_channels');
    final entries = [
      if (channel == null) ...[
        if (mayArrange)
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Rename',
            onPressed: () => _rename(context),
          ),
      ] else if (channel.temporary != null)
        for (final change in temporaryChanges(context, session, channel))
          MenuRow.of(change)
      else if (session.mayEdit(channel))
        MenuRow(
          icon: Icons.settings_outlined,
          text: 'Channel settings',
          onPressed: () => showChannelSettings(
            context,
            session,
            channel,
            open: ServerNavigation.of(context),
          ),
        ),
      if (mayArrange &&
          channel != null &&
          channel.temporary == null &&
          session.server!.groups.isNotEmpty)
        MenuRow(
          icon: Icons.drive_file_move_outline,
          text: 'Move to a group',
          onPressed: () => moveToGroup(context, session, channel),
        ),
    ];
    final mayDelete = channel == null
        ? mayArrange
        : held.contains('delete_channels');
    if (entries.isEmpty && !mayDelete) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [
        ...entries,
        if (entries.isNotEmpty && mayDelete) const MenuLine(),
        if (mayDelete)
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Delete',
            isHarmful: true,
            onPressed: () => _delete(context),
          ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'More for $name',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}

class _MoveDialog extends StatefulWidget {
  const _MoveDialog({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  late String? _groupId = widget.channel.groupId;
  bool _follows = false;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final channel = widget.channel;
    final isMoved = _groupId != channel.groupId;
    final group = session.groupOf(_groupId);
    final follows = group != null && mayFollow(channel, group);
    return AlertDialog(
      title: Text('Move ${channel.name}'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              RadioGroup<String?>(
                groupValue: _groupId,
                onChanged: (id) => setState(() => _groupId = id),
                child: Column(
                  children: [
                    const RadioListTile<String?>(
                      contentPadding: EdgeInsets.zero,
                      value: null,
                      title: Text('No group'),
                    ),
                    for (final group in session.server!.groups)
                      if (group.id == channel.groupId ||
                          group.permissions.contains('arrange_channels'))
                        RadioListTile<String?>(
                          contentPadding: EdgeInsets.zero,
                          value: group.id,
                          title: Text(group.name),
                        ),
                  ],
                ),
              ),
              if (isMoved && follows)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _follows,
                  onChanged: (value) => setState(() => _follows = value!),
                  title: Text('Follow the permissions of ${group.name}'),
                ),
              Muted(
                isMoved && follows && _follows
                    ? 'Its own permissions are dropped. You see who that '
                          'affects before anything is saved.'
                    : 'The channel keeps the permissions it has now.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: isMoved
              ? () => Navigator.pop(
                  context,
                  ChannelChange.move(
                    _groupId,
                    followsGroup: follows && _follows ? true : null,
                  ),
                )
              : null,
          child: const Text('Move'),
        ),
      ],
    );
  }
}
