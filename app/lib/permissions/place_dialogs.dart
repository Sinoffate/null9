import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/voice_sound.dart';
import '../screens/parts.dart';
import '../screens/sound_picker.dart';
import '../state/session.dart';
import '../theme/palette.dart';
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

/// Following shows who can get in, so it takes seeing the group.
bool mayFollow(Channel channel, Group group) =>
    channel.may('manage_roles') && group.permissions.contains('view_channel');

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

/// Renaming, moving and deleting a channel or group.
class PlaceMenu extends StatelessWidget {
  const PlaceMenu({super.key, required this.session, required this.place});

  final Session session;
  final Place place;

  Future<void> _rename(BuildContext context) async {
    final channel = session.channelOf(place.id);
    final api = session.api.permissions;
    if (channel == null) {
      await askName(
        context,
        session,
        title: 'Rename this group',
        label: 'Group name',
        action: 'Save',
        initial: session.nameOfPlace(place) ?? '',
        onName: (name) async {
          await api.renameGroup(session.serverId!, place.id, name);
          await session.reload();
        },
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _ChannelNameDialog(session: session, channel: channel),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final open = ServerNavigation.of(context);
    if (await deletePlace(context, session, place)) open(const ChannelsPlace());
  }

  @override
  Widget build(BuildContext context) {
    final name = session.nameOfPlace(place);
    if (name == null || !session.heldIn(place).contains('manage_channels')) {
      return const SizedBox.shrink();
    }
    final channel = session.channelOf(place.id);
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          onPressed: () => _rename(context),
          child: Text(channel == null ? 'Rename' : 'Change name and topic'),
        ),
        if (channel != null && channel.kind == ChannelKind.voice)
          MenuItemButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => _SoundDialog(session: session, channel: channel),
            ),
            child: const Text('Change sound'),
          ),
        if (channel != null && session.server!.groups.isNotEmpty)
          MenuItemButton(
            onPressed: () => moveToGroup(context, session, channel),
            child: const Text('Move to a group'),
          ),
        const Divider(),
        MenuItemButton(
          style: MenuItemButton.styleFrom(
            foregroundColor: context.palette.danger,
          ),
          onPressed: () => _delete(context),
          child: const Text('Delete'),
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

class _ChannelNameDialog extends StatefulWidget {
  const _ChannelNameDialog({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_ChannelNameDialog> createState() => _ChannelNameDialogState();
}

class _ChannelNameDialogState extends State<_ChannelNameDialog> {
  late final _name = TextEditingController(text: widget.channel.name);
  late final _topic = TextEditingController(text: widget.channel.topic);

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'Change ${widget.channel.name}',
    action: 'Save',
    onAction: () async {
      final name = _name.text.trim();
      if (name.isEmpty) throw const FormatException('Type a name first.');
      await widget.session.api.permissions.saveChannel(
        widget.channel.id,
        ChannelChange(name: name, topic: _topic.text.trim()),
      );
      await widget.session.reload();
    },
    children: [
      LabelledField(label: 'Channel name', controller: _name, autofocus: true),
      LabelledField(label: 'What it is for', controller: _topic),
    ],
  );
}

class _SoundDialog extends StatefulWidget {
  const _SoundDialog({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_SoundDialog> createState() => _SoundDialogState();
}

class _SoundDialogState extends State<_SoundDialog> {
  late VoiceSound _sound = widget.channel.sound;

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'Change the sound of ${widget.channel.name}',
    action: 'Save',
    onAction: () async {
      if (_sound == widget.channel.sound) return;
      await widget.session.api.permissions.saveChannel(
        widget.channel.id,
        ChannelChange(sound: _sound),
      );
      await widget.session.reload();
    },
    children: [
      SoundPicker(
        value: _sound,
        onChanged: (sound) => setState(() => _sound = sound),
      ),
      const Muted('People in the call switch at once.'),
    ],
  );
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
                          group.permissions.contains('manage_channels'))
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
