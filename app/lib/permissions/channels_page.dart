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
import 'place_roles.dart';
import 'ranks.dart';

/// What roles and people can do in one channel or group.
class ChannelsPage extends StatelessWidget {
  const ChannelsPage({
    super.key,
    required this.session,
    this.place,
    this.subject,
    this.held,
  });

  final Session session;
  final Place? place;
  final Subject? subject;
  final PlaceRole? held;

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
      'arrange_channels',
    );
    final others = [
      for (final place in places)
        if (place != open) place,
    ];
    // What a place that follows a group says is the group's.
    final canCopy =
        session.server!.hasPermissionParts &&
        others.isNotEmpty &&
        !session.isFollowing(open);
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
                      child: PlaceName(session, place),
                    ),
                ],
                onChanged: (place) =>
                    ServerNavigation.of(context)(ChannelsPlace(place)),
              ),
            ),
            if (canCopy)
              OutlinedButton(
                onPressed: () =>
                    copyPermissions(context, session, open, others),
                child: const Text('Copy from…'),
              ),
            if (session.explainablePlaces.contains(open) && !open.isGroup)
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
          held: held,
        ),
      ],
    );
  }
}

class PlaceName extends StatelessWidget {
  const PlaceName(this.session, this.place, {super.key});

  final Session session;
  final Place place;

  @override
  Widget build(BuildContext context) {
    final channel = session.channelOf(place.id);
    final group = session.groupOf(place.isGroup ? place.id : channel?.groupId);
    final depth =
        (group != null && !place.isGroup ? 1 : 0) +
        (group?.parentId == null ? 0 : 1);
    final icon = place.isGroup
        ? Icons.folder_outlined
        : channel?.kind == ChannelKind.voice
        ? Icons.volume_up_outlined
        : Icons.tag;
    return Padding(
      padding: EdgeInsets.only(left: 20.0 * depth),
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
              // The indent tells the rest to those who see it.
              semanticsLabel: place.isGroup && group?.parentId != null
                  ? '${session.pathOf(group!)} (group)'
                  : null,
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
    required this.held,
  });

  final Session session;
  final Place place;
  final Subject? subject;
  final PlaceRole? held;

  Future<void> _change(
    BuildContext context, {
    required bool follows,
    required String title,
  }) async {
    final api = session.api.permissions;
    final serverId = session.serverId!;
    final channel = ChannelChange(followsGroup: follows);
    final group = GroupChange(followsParent: follows);
    final isSaved = await confirmChange(
      context,
      session,
      title: title,
      attempt: () => place.isGroup
          ? api.tryGroup(serverId, place.id, group)
          : api.tryChannel(place.id, channel),
      save: (check) => place.isGroup
          ? api.saveGroup(serverId, place.id, group, check: check)
          : api.saveChannel(place.id, channel, check: check),
    );
    if (isSaved) await session.reload();
  }

  Widget? _following(BuildContext context) {
    final channel = session.channelOf(place.id);
    final groupId = place.isGroup
        ? session.groupOf(place.id)?.parentId
        : channel?.groupId;
    if (groupId == null) return null;
    final name = session.nameOfPlace(place);
    final what = place.isGroup ? 'group' : 'channel';
    // Someone may see the channel but not the group's name.
    final group = session.groupOf(groupId)?.name ?? 'its group';
    final mayChange =
        session.heldIn(place).contains('manage_channels') &&
        channel?.temporary == null;
    final groupPlace = Place.group(groupId);
    return session.isFollowing(place)
        ? _Banner(
            icon: Icons.link,
            title: 'This $what follows $group.',
            text: place.isGroup
                ? 'Its permissions change whenever those of $group do.'
                : "Its permissions change whenever the group's do.",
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
                    follows: false,
                    title: 'Give $name its own settings?',
                  ),
                  child: const Text('Give it its own settings'),
                ),
            ],
          )
        : _Banner(
            icon: Icons.link_off,
            title: 'This $what has its own settings.',
            text: 'Changes to $group do not reach it.',
            buttons: [
              if (mayChange &&
                  session.heldIn(groupPlace).contains('manage_channels'))
                OutlinedButton(
                  onPressed: () => _change(
                    context,
                    follows: true,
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
          session.outranksIn(place, Subject.person(id)) &&
          !overrides.any((entry) => entry.subject == Subject.person(id)),
    );
    if (userId != null) open(ChannelsPlace(place, Subject.person(userId)));
  }

  Widget _subjects(
    BuildContext context,
    List<PermissionOverride> overrides,
    Subject? open,
    bool isFollowing,
  ) {
    final people = [
      for (final entry in overrides)
        if (entry.subject.isPerson) entry.subject,
      if (open != null &&
          open.isPerson &&
          !overrides.any((entry) => entry.subject == open))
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
        if (session.rankIn(place, session.account.id) == 0)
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
        if (session.server!.knowsPlaceRoles) ..._heldHere(context, heading),
      ],
    );
  }

  /// The people with a role only here, or in the group that the channel follows.
  List<Widget> _heldHere(
    BuildContext context,
    Widget Function(String text) heading,
  ) {
    final all = session.heldOnlyIn(place);
    final places = [
      place,
      if (session.channelOf(place.id) case Channel(
        followsGroup: true,
        :final groupId?,
      ))
        Place.group(groupId),
    ].where(session.mayGiveSomeIn).toList();
    return [
      const SizedBox(height: 18),
      heading('People with a role only here'),
      for (final one in all)
        PickRow(
          title: session.nameOf(one.userId),
          detail: [
            session.roleName(one.roleId),
            if (one.place != place)
              'From the group ${session.nameOfPlace(one.place) ?? 'it follows'}',
          ].join('. '),
          leading: Avatar(
            id: one.userId,
            name: session.nameOf(one.userId),
            size: 24,
          ),
          isSelected: one == held,
          onTap: () =>
              ServerNavigation.of(context)(ChannelsPlace.held(place, one)),
        ),
      if (all.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text('Nobody'),
        ),
      if (places.isNotEmpty) ...[
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => givePlaceRole(context, session, places: places),
            child: const Text('Give a role here'),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final isFollowing = session.isFollowing(place);
    final everyone = server.roles.where((role) => role.isEveryone).firstOrNull;
    if (everyone == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 24,
      children: [
        ?_following(context),
        if (place.isGroup) _groupNote(),
        Loaded(
          load: () => session.api.permissions.overrides(server.id, place),
          version: (server.id, server.seq),
          builder: (context, overrides, reload) {
            final open = subject ?? Subject.role(everyone.id);
            // It may have been taken away meanwhile.
            final held = session.heldOnlyIn(place).contains(this.held)
                ? this.held
                : null;
            return ListAndDetail(
              list: _subjects(
                context,
                overrides,
                held == null ? open : null,
                isFollowing,
              ),
              detail: held != null
                  ? PlaceRoleView(session: session, held: held)
                  : OverrideEditor(
                      key: ValueKey(open),
                      session: session,
                      place: place,
                      saved: overrides.firstWhere(
                        (entry) => entry.subject == open,
                        orElse: () => PermissionOverride(open),
                      ),
                      onSaved: reload,
                    ),
              isDetailChosen: subject != null || held != null,
              backText: 'All roles and people',
              onBack: () => ServerNavigation.of(context)(ChannelsPlace(place)),
            );
          },
        ),
      ],
    );
  }

  Widget _groupNote() {
    final inside = [...session.channelsUnder(place.id)];
    final groups = session.server!.groupsIn(place.id);
    String names(bool follows) => listed([
      for (final group in groups)
        if (group.followsParent == follows) 'the group ${group.name}',
      for (final (channel, isReached) in inside)
        if (isReached == follows) channel.name,
    ]);
    final following = names(true), own = names(false);
    return Muted(
      [
        following.isEmpty
            ? 'Nothing follows this group.'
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

/// Asks which of [others] to take over in [place], and says who that affects before it is
/// saved.
Future<void> copyPermissions(
  BuildContext context,
  Session session,
  Place place,
  List<Place> others,
) async {
  final choice = await showDialog<({Place from, bool withPeople})>(
    context: context,
    builder: (_) => _CopyDialog(session, place, others),
  );
  if (choice == null || !context.mounted) return;
  final api = session.api.permissions;
  final serverId = session.serverId!;
  final (:from, :withPeople) = choice;
  final isSaved = await confirmChange(
    context,
    session,
    title:
        'Copy ${session.nameOfPlace(from)} to ${session.nameOfPlace(place)}?',
    always: true,
    attempt: () =>
        api.tryCopy(serverId, place, from: from, withPeople: withPeople),
    save: (check) => api.saveCopy(
      serverId,
      place,
      from: from,
      withPeople: withPeople,
      check: check,
    ),
  );
  if (isSaved) await session.reload();
}

class _CopyDialog extends StatefulWidget {
  const _CopyDialog(this.session, this.place, this.others);

  final Session session;
  final Place place;
  final List<Place> others;

  @override
  State<_CopyDialog> createState() => _CopyDialogState();
}

class _CopyDialogState extends State<_CopyDialog> {
  Place? _from;
  bool _withPeople = false;

  @override
  Widget build(BuildContext context) {
    final from = _from;
    return AlertDialog(
      title: const Text('Copy from another channel or group'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              DropdownButtonFormField<Place>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Copy from'),
                items: [
                  for (final place in widget.others)
                    DropdownMenuItem(
                      value: place,
                      child: PlaceName(widget.session, place),
                    ),
                ],
                onChanged: (place) => setState(() => _from = place),
              ),
              Text(
                'This replaces what roles have in '
                '${widget.session.nameOfPlace(widget.place)}.',
                style: const TextStyle(fontSize: 16),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _withPeople,
                onChanged: (value) => setState(() => _withPeople = value!),
                title: const Text('Also copy the exceptions for people'),
                subtitle: const Text('Without it, those here stay'),
              ),
              const Muted(
                'You see who that affects before anything is saved. Later changes '
                'in one place do not reach the other.',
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
          onPressed: from == null
              ? null
              : () => Navigator.pop(context, (
                  from: from,
                  withPeople: _withPeople,
                )),
          child: const Text('Go on'),
        ),
      ],
    );
  }
}
