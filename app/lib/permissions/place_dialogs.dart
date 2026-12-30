import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/call_places.dart';
import '../screens/channel_settings.dart';
import '../screens/menu_parts.dart';
import '../screens/temporary_channel.dart';
import '../state/session.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';

/// Asks for the name of a new group, in [parent] if there is one. Answers with its place, once
/// it is there and the person can see it.
Future<Place?> makeGroup(
  BuildContext context,
  Session session, {
  Group? parent,
}) async {
  String? groupId;
  await askName(
    context,
    session,
    title: parent == null
        ? 'Make a channel group'
        : 'Make a group in ${parent.name}',
    label: 'Group name',
    action: 'Make group',
    onName: (name) async {
      groupId = await session.api.permissions.createGroup(
        session.serverId!,
        name,
        parentId: parent?.id,
      );
      await session.reload();
    },
  );
  final place = groupId == null ? null : Place.group(groupId!);
  return session.nameOfPlace(place ?? const Place.group('')) == null
      ? null
      : place;
}

/// Whether someone who may do what is in [held] in a channel or group can make it follow
/// [group]. Following shows who can get in, so it takes more than moving it there.
bool mayFollow(Set<String> held, Group group) =>
    held.containsAll(const {
      'view_channel',
      'change_channel_permissions',
      'manage_channels',
    }) &&
    group.permissions.containsAll(const {'view_channel', 'manage_channels'});

/// The groups where [group] can go, apart from none. Groups go one level deep, so one that
/// holds groups goes nowhere.
List<Group> groupsFor(ServerDetails server, Group group) => [
  if (server.hasInnerGroups && server.groupsIn(group.id).isEmpty)
    for (final other in server.groupsIn(null))
      if (other.id != group.id &&
          (other.id == group.parentId ||
              other.permissions.contains('arrange_channels')))
        other,
];

/// Asks where to move [channel], and says who that affects before it is saved. Answers
/// with what was done.
Future<ChannelChange?> moveToGroup(
  BuildContext context,
  Session session,
  Channel channel,
) async {
  final chosen = await showDialog<_Destination>(
    context: context,
    builder: (_) => _MoveDialog(
      session: session,
      place: Place.channel(channel.id),
      groupId: channel.groupId,
      groups: [
        for (final group in session.server!.groups)
          if (group.id == channel.groupId ||
              group.permissions.contains('arrange_channels'))
            group,
      ],
    ),
  );
  if (chosen == null || !context.mounted) return null;
  final change = ChannelChange.move(
    chosen.groupId,
    followsGroup: chosen.follows ? true : null,
  );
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

/// The same for a group that goes into another one, or out of it.
Future<GroupChange?> moveIntoGroup(
  BuildContext context,
  Session session,
  Group group,
) async {
  final chosen = await showDialog<_Destination>(
    context: context,
    builder: (_) => _MoveDialog(
      session: session,
      place: Place.group(group.id),
      groupId: group.parentId,
      groups: groupsFor(session.server!, group),
    ),
  );
  if (chosen == null || !context.mounted) return null;
  final change = GroupChange(
    parent: (id: chosen.groupId),
    followsParent: chosen.follows ? true : null,
  );
  final api = session.api.permissions;
  final serverId = session.serverId!;
  final parent = session.groupOf(chosen.groupId)?.name;
  final isSaved = await confirmChange(
    context,
    session,
    title: parent == null
        ? 'Take ${group.name} out of its group?'
        : 'Move ${group.name} to $parent?',
    attempt: () => api.tryGroup(serverId, group.id, change),
    save: (check) => api.saveGroup(serverId, group.id, change, check: check),
  );
  if (!isSaved) return null;
  await session.reload();
  return change;
}

/// True once [place] is deleted.
Future<bool> deletePlace(BuildContext context, Session session, Place place) {
  final serverId = session.serverId!;
  final server = session.server!;
  final hasGroups = place.isGroup && server.groupsIn(place.id).isNotEmpty;
  final parent = place.isGroup
      ? session.groupOf(session.groupOf(place.id)?.parentId)
      : null;
  final inside = hasGroups ? 'Its channels and groups' : 'Its channels';
  return askFirst(
    context,
    session,
    title: 'Delete ${session.nameOfPlace(place)}?',
    text: place.isGroup
        ? '$inside ${parent == null ? 'stay' : 'go to ${parent.name}'}, with '
              'the permissions they have now.'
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
    final group = session.groupOf(place.id);
    final server = session.server!;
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
        if (group != null && mayArrange && groupsFor(server, group).isNotEmpty)
          MenuRow(
            icon: Icons.drive_file_move_outline,
            text: 'Move to a group',
            onPressed: () => moveIntoGroup(context, session, group),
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
            CallPlaces.of(context).settings,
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

typedef _Destination = ({String? groupId, bool follows});

/// Asks which of [groups] the channel or group at [place] goes to. It is in [groupId] now.
class _MoveDialog extends StatefulWidget {
  const _MoveDialog({
    required this.session,
    required this.place,
    required this.groupId,
    required this.groups,
  });

  final Session session;
  final Place place;
  final String? groupId;
  final List<Group> groups;

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  late String? _groupId = widget.groupId;
  bool _follows = false;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final place = widget.place;
    final isMoved = _groupId != widget.groupId;
    final group = session.groupOf(_groupId);
    final follows = group != null && mayFollow(session.heldIn(place), group);
    return AlertDialog(
      title: Text('Move ${session.nameOfPlace(place) ?? ''}'),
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
                    for (final group in widget.groups)
                      RadioListTile<String?>(
                        contentPadding: EdgeInsets.zero,
                        value: group.id,
                        title: Text(session.pathOf(group)),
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
                    : 'The ${place.isGroup ? 'group' : 'channel'} keeps the '
                          'permissions it has now.',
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
              ? () => Navigator.pop(context, (
                  groupId: _groupId,
                  follows: follows && _follows,
                ))
              : null,
          child: const Text('Move'),
        ),
      ],
    );
  }
}
