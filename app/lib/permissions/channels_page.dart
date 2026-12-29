import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'override_editor.dart';
import 'parts.dart';
import 'place_dialogs.dart';
import 'ranks.dart';

/// What roles and people can do in one channel or group.
class ChannelsPage extends StatelessWidget {
  const ChannelsPage({
    super.key,
    required this.session,
    this.place,
    this.subject,
  });

  final Session session;
  final Place? place;
  final Subject? subject;

  @override
  Widget build(BuildContext context) {
    final places = session.manageablePlaces;
    final chosen = place;
    if (chosen != null && !places.contains(chosen)) {
      return const Text(
        'That channel or group is gone, or you may no longer change who can '
        'do what there.',
        style: TextStyle(fontSize: 16),
      );
    }
    final current = session.channel;
    final open =
        chosen ??
        places
            .where((place) => !place.isGroup && place.id == current?.id)
            .firstOrNull ??
        places.first;
    final canMakeGroups = session.server!.permissions.contains(
      'manage_channels',
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 320,
              child: DropdownButtonFormField<Place>(
                key: ValueKey(open),
                initialValue: open,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Channel or group',
                ),
                items: [
                  for (final place in places)
                    DropdownMenuItem(
                      value: place,
                      child: _PlaceName(session, place),
                    ),
                ],
                onChanged: (place) =>
                    ServerNavigation.of(context)(ChannelsPlace(place)),
              ),
            ),
            if (!open.isGroup)
              OutlinedButton(
                onPressed: () => ServerNavigation.of(context)(
                  WhyPlace(
                    channelId: open.id,
                    userId: subject?.isPerson ?? false ? subject!.id : null,
                  ),
                ),
                child: const Text('Why can they do this?'),
              ),
            PlaceMenu(session: session, place: open),
            if (canMakeGroups)
              TextButton.icon(
                onPressed: () async {
                  final open = ServerNavigation.of(context);
                  final place = await makeGroup(context, session);
                  if (session.manageablePlaces.contains(place)) {
                    open(ChannelsPlace(place));
                  }
                },
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('Make a group'),
              ),
          ],
        ),
        _PlacePermissions(
          key: ValueKey(open),
          session: session,
          place: open,
          subject: subject,
        ),
      ],
    );
  }
}

class _PlaceName extends StatelessWidget {
  const _PlaceName(this.session, this.place);

  final Session session;
  final Place place;

  @override
  Widget build(BuildContext context) {
    final channel = session.channelOf(place.id);
    final icon = place.isGroup
        ? Icons.folder_outlined
        : channel?.kind == ChannelKind.voice
        ? Icons.volume_up_outlined
        : Icons.tag;
    return Padding(
      padding: EdgeInsets.only(left: channel?.groupId == null ? 0 : 20),
      child: Row(
        spacing: 8,
        children: [
          Icon(icon, size: 18),
          Flexible(
            child: Text(
              [
                session.nameOfPlace(place) ?? '',
                if (place.isGroup) '(group)',
              ].join(' '),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlacePermissions extends StatelessWidget {
  const _PlacePermissions({
    super.key,
    required this.session,
    required this.place,
    required this.subject,
  });

  final Session session;
  final Place place;
  final Subject? subject;

  Future<void> _change(
    BuildContext context,
    ChannelChange change, {
    required String title,
  }) async {
    final api = session.api.permissions;
    final isSaved = await confirmChange(
      context,
      session,
      title: title,
      attempt: () => api.tryChannel(place.id, change),
      save: (check) => api.saveChannel(place.id, change, check: check),
    );
    if (isSaved) await session.reload();
  }

  Widget? _following(BuildContext context) {
    final channel = session.channelOf(place.id);
    final groupId = channel?.groupId;
    if (channel == null || groupId == null) return null;
    // Someone may see the channel but not the group's name.
    final group = session.groupOf(groupId)?.name ?? 'its group';
    final mayChange =
        channel.may('manage_channels') && channel.temporary == null;
    final groupPlace = Place.group(groupId);
    return channel.followsGroup
        ? _Banner(
            icon: Icons.link,
            title: 'This channel follows $group.',
            text: "Its permissions change whenever the group's do.",
            buttons: [
              if (session.manageablePlaces.contains(groupPlace))
                OutlinedButton(
                  onPressed: () => ServerNavigation.of(context)(
                    ChannelsPlace(groupPlace, subject),
                  ),
                  child: Text('Open $group'),
                ),
              if (mayChange)
                OutlinedButton(
                  onPressed: () => _change(
                    context,
                    const ChannelChange(followsGroup: false),
                    title: 'Give ${channel.name} its own settings?',
                  ),
                  child: const Text('Give it its own settings'),
                ),
            ],
          )
        : _Banner(
            icon: Icons.link_off,
            title: 'This channel has its own settings.',
            text: 'Changes to $group do not reach it.',
            buttons: [
              if (mayChange)
                OutlinedButton(
                  onPressed: () => _change(
                    context,
                    const ChannelChange(followsGroup: true),
                    title: 'Follow $group again?',
                  ),
                  child: Text('Follow $group again'),
                ),
            ],
          );
  }

  Future<void> _addPerson(
    BuildContext context,
    List<PermissionOverride> overrides,
  ) async {
    final open = ServerNavigation.of(context);
    final userId = await pickPerson(
      context,
      session,
      title: 'Make an exception for someone',
      where: (id) =>
          session.outranks(Subject.person(id)) &&
          !overrides.any((entry) => entry.subject == Subject.person(id)),
    );
    if (userId != null) open(ChannelsPlace(place, Subject.person(userId)));
  }

  Widget _subjects(
    BuildContext context,
    List<PermissionOverride> overrides,
    Subject open,
    bool isFollowing,
  ) {
    final people = [
      for (final entry in overrides)
        if (entry.subject.isPerson) entry.subject,
      if (open.isPerson && !overrides.any((entry) => entry.subject == open))
        open,
    ];
    Widget row(Subject subject) {
      final name = session.nameOfSubject(subject);
      return PickRow(
        title: name,
        detail:
            subject.isPerson ||
                overrides.any((entry) => entry.subject == subject)
            ? null
            : 'Nothing set here',
        leading: subject.isPerson
            ? Avatar(id: subject.id, name: name, size: 24)
            : const Icon(Icons.person_outline, size: 20),
        isSelected: subject == open,
        onTap: () =>
            ServerNavigation.of(context)(ChannelsPlace(place, subject)),
      );
    }

    Widget heading(String text) => Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Muted(text),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('Roles'),
        for (final role in session.server!.roles) row(Subject.role(role.id)),
        const SizedBox(height: 18),
        heading('Exceptions for one person'),
        for (final person in people) row(person),
        if (people.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text('None'),
          ),
        const SizedBox(height: 12),
        if (session.myRank == 0)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Muted(
              'You need a ranked role to make exceptions for people',
            ),
          )
        else if (!isFollowing)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: () => _addPerson(context, overrides),
              child: const Text('Add a person'),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final isFollowing = session.channelOf(place.id)?.followsGroup ?? false;
    final everyone = server.roles.where((role) => role.isEveryone).firstOrNull;
    if (everyone == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 24,
      children: [
        ?_following(context),
        if (place.isGroup) _groupNote(server),
        Loaded(
          load: () => session.api.permissions.overrides(server.id, place),
          version: (server.id, server.seq),
          builder: (context, overrides, reload) {
            final open = subject ?? Subject.role(everyone.id);
            return ListAndDetail(
              list: _subjects(context, overrides, open, isFollowing),
              detail: OverrideEditor(
                key: ValueKey(open),
                session: session,
                place: place,
                saved: overrides.firstWhere(
                  (entry) => entry.subject == open,
                  orElse: () => PermissionOverride(open),
                ),
                onSaved: reload,
              ),
              isDetailChosen: subject != null,
              backText: 'All roles and people',
              onBack: () => ServerNavigation.of(context)(ChannelsPlace(place)),
            );
          },
        ),
      ],
    );
  }

  Widget _groupNote(ServerDetails server) {
    final inside = [
      for (final channel in server.channels)
        if (channel.groupId == place.id) channel,
    ];
    String names(bool follows) => listed([
      for (final channel in inside)
        if (channel.followsGroup == follows) channel.name,
    ]);
    final following = names(true), own = names(false);
    return Muted(
      [
        following.isEmpty
            ? 'No channel follows this group.'
            : 'Followed by $following.',
        if (own.isNotEmpty) 'With their own settings: $own.',
        "Channels you can't see are not listed.",
      ].join(' '),
      size: 15,
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.title,
    required this.text,
    required this.buttons,
  });

  final IconData icon;
  final String title;
  final String text;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final about = Row(
      spacing: 14,
      children: [
        Icon(icon, size: 20),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$title ',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: text),
              ],
            ),
            style: const TextStyle(fontSize: 16),
          ),
        ),
      ],
    );
    final actions = Wrap(spacing: 12, runSpacing: 8, children: buttons);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: palette.muted),
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 760
            ? Row(
                spacing: 14,
                children: [
                  Expanded(child: about),
                  actions,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [about, if (buttons.isNotEmpty) actions],
              ),
      ),
    );
  }
}
