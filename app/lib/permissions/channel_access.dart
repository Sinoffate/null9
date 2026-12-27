import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/voice_sound.dart';
import '../screens/parts.dart';
import '../screens/sound_picker.dart';
import '../state/session.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'ranks.dart';

/// What a new channel starts with.
typedef FirstOverrides = ({
  List<PermissionOverride> overrides,
  bool addsToGroup,
});

/// Where a new channel goes, who can see it, and who can use it: send messages in a
/// text channel, or join a voice channel.
@immutable
class ChannelAccess {
  const ChannelAccess({this.groupId, this.viewers, this.users});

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

  /// The only ones who can see it. Null leaves that to the group, or to what roles
  /// allow in the whole server.
  final List<Subject>? viewers;

  /// The only ones who can use it, in the same way.
  final List<Subject>? users;

  /// This in another group. Drops the choices that the person may not make there.
  ChannelAccess inGroup(Session session, String? groupId, ChannelKind kind) =>
      ChannelAccess(
        groupId: groupId,
        viewers: _maySet(session, groupId, _view) ? viewers : null,
        users: _maySet(session, groupId, kind.use) ? users : null,
      );

  /// Whoever can no longer see it can't use it either.
  ChannelAccess withViewers(List<Subject>? viewers) => ChannelAccess(
    groupId: groupId,
    viewers: viewers,
    users: viewers == null
        ? users
        : users?.where(viewers.contains).toList(growable: false),
  );

  /// Whoever can use it must see it.
  ChannelAccess withUsers(List<Subject>? users) => ChannelAccess(
    groupId: groupId,
    viewers: viewers == null
        ? null
        : [
            ...{...?viewers, ...?users},
          ],
    users: users,
  );

  /// Sent along while making the channel, so that it is never open for a moment.
  Future<FirstOverrides> firstOverrides(
    Session session,
    ChannelKind kind,
  ) async {
    final viewers = this.viewers;
    final users = this.users;
    if (viewers == null && users == null) {
      return (overrides: const <PermissionOverride>[], addsToGroup: false);
    }
    // Its own settings take the place of the group's. Without a choice of who sees it,
    // that would open a channel in a private group, so it starts with the group's then.
    final addsToGroup = groupId != null && viewers == null && users != null;
    final old = {
      if (addsToGroup)
        for (final entry in await session.api.permissions.overrides(
          session.serverId!,
          Place.group(groupId!),
        ))
          entry.subject: entry,
    };
    final everyone = Subject.role(
      session.server!.roles.firstWhere((role) => role.isEveryone).id,
    );
    final changes = <Subject, Map<String, Setting>>{};
    void only(String permission, List<Subject> allowed) {
      for (final MapEntry(key: subject, value: entry) in old.entries) {
        // The server keeps what is set for those who rank higher.
        if (entry.allow.contains(permission) && session.outranks(subject)) {
          (changes[subject] ??= {})[permission] = Setting.notSet;
        }
      }
      (changes[everyone] ??= {})[permission] = Setting.deny;
      for (final subject in allowed) {
        (changes[subject] ??= {})[permission] = Setting.allow;
      }
    }

    if (viewers != null) only(_view, viewers);
    if (users != null) only(kind.use, users);
    return (
      overrides: [
        for (final MapEntry(key: subject, value: settings) in changes.entries)
          (old[subject] ?? PermissionOverride(subject)).withChanges(settings),
      ],
      addsToGroup: addsToGroup,
    );
  }
}

const _view = 'view_channel';

/// Those whom nothing can shut out.
const _always = 'the owner and administrators';

extension on ChannelKind {
  /// The permission to do what the channel is for.
  String get use => this == ChannelKind.voice ? 'connect' : 'send_messages';

  String get useWords =>
      this == ChannelKind.voice ? 'join it' : 'send messages';
}

/// Whether the server's default role gives [permission] to everyone.
bool _isOpen(Session session, String permission) => session.server!.roles.any(
  (role) => role.isEveryone && role.permissions.contains(permission),
);

/// Whether this person may choose who has [permission] in a new channel in [groupId].
bool _maySet(Session session, String? groupId, String permission) {
  final held = groupId == null
      ? session.server!.permissions
      : session.heldIn(Place.group(groupId));
  return session.myRank > 0 &&
      held.containsAll({'manage_roles', _view, permission});
}

/// Whether the person making the channel is among [allowed]. Null stands for no choice.
bool _hasMe(Session session, List<Subject>? allowed) {
  if (allowed == null) return true;
  if (session.server!.permissions.contains('administrator')) return true;
  final mine = session.memberOf(session.account.id)?.roleIds ?? const {};
  return allowed.any((one) => !one.isPerson && mine.contains(one.id));
}

/// The group that a new channel goes into. Shows nothing if there is none to choose.
class ChannelGroupPicker extends StatelessWidget {
  const ChannelGroupPicker({
    super.key,
    required this.session,
    required this.groupId,
    required this.onChanged,
  });

  final Session session;
  final String? groupId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final groups = [
      for (final group in server.groups)
        if (group.permissions.contains('manage_channels')) group,
    ];
    if (groups.isEmpty) return const SizedBox.shrink();
    return DropdownButtonFormField<String?>(
      initialValue: groupId,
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
      onChanged: onChanged,
    );
  }
}

/// What few people need when they make a channel. It starts closed, and says in one line
/// what is set.
class AdvancedChannelSettings extends StatelessWidget {
  const AdvancedChannelSettings({
    super.key,
    required this.session,
    required this.kind,
    required this.value,
    required this.onChanged,
    required this.sound,
    required this.onSoundChanged,
  });

  final Session session;
  final ChannelKind kind;
  final ChannelAccess value;
  final ValueChanged<ChannelAccess> onChanged;

  /// Only for a voice channel.
  final VoiceSound sound;
  final ValueChanged<VoiceSound> onSoundChanged;

  String get _summary => [
    _accessInWords,
    if (kind == ChannelKind.voice) soundInWords(sound),
  ].join('. ');

  String get _accessInWords {
    if (value.viewers == null && value.users == null) {
      final group = session.groupOf(value.groupId)?.name;
      if (group != null) return 'Same as the group $group';
      return switch ((_isOpen(session, _view), _isOpen(session, kind.use))) {
        (true, true) => 'Everyone can see it and ${kind.useWords}',
        (true, false) => 'Everyone can see it',
        _ => 'Set by the roles of the server',
      };
    }
    return [
      if (value.viewers case final viewers?)
        'Only ${_names(viewers)} can see it',
      if (value.users case final users?)
        'Only ${_names(users)} can ${kind.useWords}',
    ].join('. ');
  }

  String _names(List<Subject> allowed) =>
      allowed.isEmpty ? _always : listed(allowed.map(session.nameOfSubject));

  @override
  Widget build(BuildContext context) {
    final group = session.groupOf(value.groupId)?.name;
    final isLimited = value.viewers != null || value.users != null;
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 16, bottom: 8),
        shape: const Border(),
        title: const Text('Advanced settings'),
        subtitle: Muted(_summary),
        // Or closing it would forget that the person picked a bitrate.
        maintainState: true,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              _Choice(
                session: session,
                title: 'Who can see it',
                permission: _view,
                doing: 'see it',
                group: group,
                mayChoose: _maySet(session, value.groupId, _view),
                chosen: value.viewers,
                onChanged: (viewers) => onChanged(value.withViewers(viewers)),
              ),
              _Choice(
                session: session,
                title: 'Who can ${kind.useWords}',
                permission: kind.use,
                doing: kind.useWords,
                group: group,
                mayChoose: _maySet(session, value.groupId, kind.use),
                chosen: value.users,
                onChanged: (users) => onChanged(value.withUsers(users)),
              ),
              if (value.viewers != null && value.users != null)
                Muted('Whoever can ${kind.useWords} can also see it.'),
              if (isLimited)
                Muted(
                  [
                    'The owner and administrators can always do everything.',
                    if (group != null &&
                        value.viewers == null &&
                        !session.isOwner)
                      'Roles above yours keep what they may do in $group.',
                  ].join(' '),
                ),
              if (!_hasMe(session, value.viewers))
                const Note(
                  text:
                      'You will not see this channel yourself, unless you allow a '
                      'role that you have.',
                )
              else if (!_hasMe(session, value.users))
                Note(
                  text:
                      'You will not be able to ${kind.useWords} yourself, unless '
                      'you allow a role that you have'
                      '${group == null ? '' : ', or $group already does'}.',
                ),
              if (kind == ChannelKind.voice) ...[
                Semantics(
                  header: true,
                  child: const Text('Sound', style: TextStyle(fontSize: 15)),
                ),
                SoundPicker(value: sound, onChanged: onSoundChanged),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Leaves one permission as it is elsewhere, or gives it only to those who are chosen.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.session,
    required this.title,
    required this.permission,
    required this.doing,
    required this.group,
    required this.mayChoose,
    required this.chosen,
    required this.onChanged,
  });

  final Session session;
  final String title;
  final String permission;
  final String doing;
  final String? group;
  final bool mayChoose;
  final List<Subject>? chosen;
  final ValueChanged<List<Subject>?> onChanged;

  Future<void> _addPerson(BuildContext context, List<Subject> chosen) async {
    final userId = await pickPerson(
      context,
      session,
      title: 'Who else can $doing?',
      where: (id) {
        final person = Subject.person(id);
        return session.outranks(person) && !chosen.contains(person);
      },
    );
    if (userId != null) onChanged([...chosen, Subject.person(userId)]);
  }

  Widget _role(Role role, List<Subject> chosen) {
    final subject = Subject.role(role.id);
    return FilterChip(
      label: Text(session.nameOfSubject(subject)),
      selected: chosen.contains(subject),
      onSelected: (isOn) => onChanged([
        for (final one in chosen)
          if (one != subject) one,
        if (isOn) subject,
      ]),
    );
  }

  Widget _person(Subject person, List<Subject> chosen) => InputChip(
    label: Text(session.nameOfSubject(person)),
    deleteButtonTooltipMessage: 'Leave out ${session.nameOfSubject(person)}',
    onDeleted: () => onChanged([
      for (final one in chosen)
        if (one != person) one,
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final roles = session.server!.roles;
    final group = this.group;
    final (usual, detail) = switch (group) {
      final group? => ('The same as in $group', null),
      null when _isOpen(session, permission) => (
        'Everyone',
        "The server's default role",
      ),
      null => ('Whoever may do so in the whole server', null),
    };
    // Looks like the label of a text field.
    final heading = Text(title, style: const TextStyle(fontSize: 15));
    if (!mayChoose) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [heading, Text('$usual. You may not change this here.')],
      );
    }
    final chosen = this.chosen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        RadioGroup<bool>(
          groupValue: chosen != null,
          onChanged: (isLimited) => onChanged(isLimited! ? const [] : null),
          child: Column(
            children: [
              RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text(usual),
                subtitle: detail == null ? null : Text(detail),
              ),
              const RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Only roles and people you choose'),
              ),
            ],
          ),
        ),
        if (chosen != null && chosen.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Muted('Nobody chosen yet. Only $_always can $doing.'),
          ),
        if (chosen != null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final role in roles)
                if (!role.isEveryone && session.outranks(Subject.role(role.id)))
                  _role(role, chosen),
              for (final subject in chosen)
                if (subject.isPerson) _person(subject, chosen),
              ActionChip(
                avatar: const Icon(Icons.person_add_alt, size: 18),
                label: const Text('Add a person'),
                onPressed: () => _addPerson(context, chosen),
              ),
            ],
          ),
      ],
    );
  }
}
