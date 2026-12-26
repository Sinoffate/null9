import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import 'models.dart';
import 'parts.dart';
import 'ranks.dart';

/// Where a new channel goes, and who can see it.
@immutable
class ChannelAccess {
  const ChannelAccess({
    this.groupId,
    this.isPrivate = false,
    this.allowed = const [],
  });

  /// Outside any group, if this person may make channels there.
  factory ChannelAccess.first(Session session) => ChannelAccess(
    groupId: session.server!.permissions.contains('manage_channels')
        ? null
        : session.server!.groups
              .where((group) => group.permissions.contains('manage_channels'))
              .firstOrNull
              ?.id,
  );

  final String? groupId;
  final bool isPrivate;

  /// Who is let into a private channel.
  final List<Subject> allowed;

  /// Sent along while making the channel, so that it is never open for a moment.
  List<PermissionOverride> overridesFor(Session session) {
    if (!isPrivate) return const [];
    const view = {'view_channel'};
    final everyone = session.server!.roles.firstWhere((r) => r.isEveryone);
    return [
      PermissionOverride(Subject.role(everyone.id), deny: view),
      for (final subject in allowed) PermissionOverride(subject, allow: view),
    ];
  }
}

/// Whether this person may make a private channel in [groupId].
bool _mayHide(Session session, String? groupId) {
  final held = groupId == null
      ? session.server!.permissions
      : session.heldIn(Place.group(groupId));
  return session.myRank > 0 &&
      held.containsAll({'manage_roles', 'view_channel'});
}

/// Whether they still get into a private channel that they make.
bool _staysIn(Session session, ChannelAccess access) =>
    session.server!.permissions.contains('administrator') ||
    access.allowed.any(
      (subject) =>
          !subject.isPerson &&
          (session.memberOf(session.account.id)?.roleIds.contains(subject.id) ??
              false),
    );

class ChannelAccessPicker extends StatelessWidget {
  const ChannelAccessPicker({
    super.key,
    required this.session,
    required this.value,
    required this.onChanged,
  });

  final Session session;
  final ChannelAccess value;
  final ValueChanged<ChannelAccess> onChanged;

  void _setAllowed(List<Subject> allowed) => onChanged(
    ChannelAccess(groupId: value.groupId, isPrivate: true, allowed: allowed),
  );

  Future<void> _addPerson(BuildContext context) async {
    final userId = await pickPerson(
      context,
      session,
      title: 'Who else can see it?',
      where: (id) {
        final person = Subject.person(id);
        return session.outranks(person) && !value.allowed.contains(person);
      },
    );
    if (userId != null) {
      _setAllowed([...value.allowed, Subject.person(userId)]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final groups = [
      for (final group in server.groups)
        if (group.permissions.contains('manage_channels')) group,
    ];
    final mayHide = _mayHide(session, value.groupId);
    final group = session.groupOf(value.groupId)?.name;
    final roles = [
      for (final role in server.roles)
        if (!role.isEveryone && session.outranks(Subject.role(role.id)))
          Subject.role(role.id),
    ];
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (groups.isNotEmpty)
            DropdownButtonFormField<String?>(
              initialValue: value.groupId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Group'),
              items: [
                if (server.permissions.contains('manage_channels'))
                  const DropdownMenuItem(value: null, child: Text('No group')),
                for (final group in groups)
                  DropdownMenuItem(
                    value: group.id,
                    child: Text(group.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => onChanged(
                ChannelAccess(
                  groupId: id,
                  isPrivate: value.isPrivate && _mayHide(session, id),
                  allowed: value.allowed,
                ),
              ),
            ),
          if (!mayHide)
            Text(
              group == null
                  ? "You can't make a private channel here. Everyone on the "
                        'server will see it.'
                  : "You can't make a private channel in $group. Everyone who "
                        'sees the group will see it.',
              style: const TextStyle(fontSize: 16),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Muted('Who can see it'),
                RadioGroup<bool>(
                  groupValue: value.isPrivate,
                  onChanged: (isPrivate) => onChanged(
                    ChannelAccess(
                      groupId: value.groupId,
                      isPrivate: isPrivate!,
                      allowed: value.allowed,
                    ),
                  ),
                  child: Column(
                    children: [
                      RadioListTile<bool>(
                        contentPadding: EdgeInsets.zero,
                        value: false,
                        title: Text(
                          group == null ? 'Everyone' : 'The same as $group',
                        ),
                        subtitle: group == null
                            ? null
                            : const Text('It follows the group'),
                      ),
                      const RadioListTile<bool>(
                        contentPadding: EdgeInsets.zero,
                        value: true,
                        title: Text('Only roles and people you choose'),
                      ),
                    ],
                  ),
                ),
                if (value.isPrivate) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final role in roles)
                        FilterChip(
                          label: Text(session.nameOfSubject(role)),
                          selected: value.allowed.contains(role),
                          onSelected: (isOn) => _setAllowed([
                            for (final subject in value.allowed)
                              if (subject != role) subject,
                            if (isOn) role,
                          ]),
                        ),
                      for (final person in value.allowed)
                        if (person.isPerson)
                          InputChip(
                            label: Text(session.nameOfSubject(person)),
                            deleteButtonTooltipMessage:
                                'Leave out ${session.nameOfSubject(person)}',
                            onDeleted: () => _setAllowed([
                              for (final subject in value.allowed)
                                if (subject != person) subject,
                            ]),
                          ),
                      ActionChip(
                        avatar: const Icon(Icons.person_add_alt, size: 18),
                        label: const Text('Add a person'),
                        onPressed: () => _addPerson(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Muted(
                    _staysIn(session, value)
                        ? 'The owner and administrators can always see it.'
                        : 'You will not see it yourself unless you allow a '
                              'role that you have. The owner and '
                              'administrators can always see it.',
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
