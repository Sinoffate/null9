import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';
import 'reason_text.dart';

/// Every permission for one person in one channel, with what decided it.
class WhyPage extends StatelessWidget {
  const WhyPage({
    super.key,
    required this.session,
    this.userId,
    this.channelId,
  });

  final Session session;
  final String? userId;
  final String? channelId;

  /// The setting behind [reason], if this person may open it.
  ServerPlace? _source(Reason reason, String? groupId, String channelId) {
    final place = groupId == null
        ? Place.channel(channelId)
        : Place.group(groupId);
    final everyone = session.server!.roles
        .where((role) => role.isEveryone)
        .firstOrNull;
    final role = reason.roleIds.firstOrNull;
    final source = switch (reason.decidedBy) {
      'override_for_person' => ChannelsPlace(place, Subject.person(userId!)),
      'override_for_roles' when role != null => ChannelsPlace(
        place,
        Subject.role(role),
      ),
      'override_for_everyone' when everyone != null => ChannelsPlace(
        place,
        Subject.role(everyone.id),
      ),
      'roles' ||
      'role_held_here' ||
      'administrator' ||
      'never' ||
      'always' when role != null => RolesPlace(role),
      _ => null,
    };
    if (source is ChannelsPlace && !session.manageablePlaces.contains(place)) {
      return null;
    }
    return source != null && session.mayOpen(source) ? source : null;
  }

  Widget _limit(BuildContext context, RoleLimit limit, LimitReason reason) {
    final roles = listed([
      for (final id in reason.roleIds) session.roleName(id),
    ]);
    final source = switch (reason.roleIds.firstOrNull) {
      final id? when session.mayOpen(RolesPlace(id)) => RolesPlace(id),
      _ => null,
    };
    return PermissionRow(
      title: limit.title,
      detail: switch (reason.most) {
        final most? => '${limit.inWords(most)}, from the role $roles',
        null => "The server's limit",
      },
      keepsBeside: true,
      control: source == null
          ? null
          : OutlinedButton(
              onPressed: () => ServerNavigation.of(context)(source),
              child: Text(
                'Open',
                semanticsLabel: 'Open the setting for: ${limit.title}',
              ),
            ),
    );
  }

  Widget _reasons(BuildContext context, Reasons reasons, String channelId) {
    final palette = context.palette;
    final name = session.nameOf(userId!);
    final kind = session.channelOf(channelId)?.kind;
    final byName = {
      for (final reason in reasons.all) reason.permission: reason,
    };
    final roles = [
      for (final role in session.rolesOf(userId!)) role.name,
      'Everyone',
    ];
    final onlyHere = [
      for (final role in session.rolesOnlyIn(Place.channel(channelId), userId!))
        role.name,
    ];
    Widget row(PermissionInfo permission, Reason reason) {
      final source = _source(reason, reasons.groupId, channelId);
      final colour = reason.isAllowed ? palette.text : palette.danger;
      return PermissionRow(
        title: permission.here,
        detail: [
          reasonText(
            session,
            reason,
            name: name,
            groupId: reasons.groupId,
            heldIn: session.whereHeld(reason, userId!, channelId),
          ),
          if (reason.isAllowed && !reason.mayGive) 'Not to give to others',
        ].join('. '),
        keepsBeside: true,
        control: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(
              reason.isAllowed ? Icons.check : Icons.close,
              size: 18,
              color: colour,
            ),
            SizedBox(
              width: 64,
              child: Text(
                reason.isAllowed ? 'Can' : 'Cannot',
                style: TextStyle(
                  fontSize: 16,
                  color: colour,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            SizedBox(
              width: 72,
              child: source == null
                  ? null
                  : OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () => ServerNavigation.of(context)(source),
                      child: Text(
                        'Open',
                        semanticsLabel:
                            'Open the setting for: ${permission.here}',
                      ),
                    ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final permission in session.permissionRows.forPlace(kind).each)
          if (byName[permission.name] case final reason?)
            row(permission, reason),
        if (reasons.limits.isNotEmpty) ...[
          const SizedBox(height: 24),
          const SectionTitle('Limits'),
          for (final reason in reasons.limits)
            if (RoleLimit.named(reason.limit) case final limit?)
              _limit(context, limit, reason),
        ],
        if (reasons.protectedBy.isNotEmpty) ...[
          const SizedBox(height: 24),
          SectionTitle('Who can act on $name'),
          for (final MapEntry(key: roleId, value: acts)
              in reasons.protectedBy.entries)
            for (final MapEntry(key: act, value: by) in acts.entries)
              PermissionRow(
                title: act.title,
                detail:
                    'Only ${session.actorsText(by)}, because of the role '
                    '${session.roleName(roleId)}',
                control: null,
              ),
          const SizedBox(height: 8),
          const Muted('The owner and administrators always can.'),
        ],
        if (reasons.handsOut.isNotEmpty) ...[
          const SizedBox(height: 18),
          Muted(
            '$name can hand out '
            '${listed(reasons.handsOut.map(session.roleName))}.',
            size: 15,
          ),
        ],
        const SizedBox(height: 18),
        Muted(
          '$name has the ${roles.length == 1 ? 'role' : 'roles'} '
          '${listed(roles)}.',
          size: 15,
        ),
        if (onlyHere.isNotEmpty)
          Muted('Only here: ${listed(onlyHere)}.', size: 15),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final channels = [
      for (final place in session.explainablePlaces)
        if (!place.isGroup) session.channelOf(place.id)!,
    ];
    if (channels.isEmpty) {
      return const Text(
        'There is no channel where you may see this.',
        style: TextStyle(fontSize: 16),
      );
    }
    final channel =
        channels.where((channel) => channel.id == channelId).firstOrNull ??
        channels.where((c) => c.id == session.channel?.id).firstOrNull ??
        channels.first;
    final person = userId == null ? null : session.memberOf(userId!);
    void open(WhyPlace place) => ServerNavigation.of(context)(place);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await pickPerson(
                  context,
                  session,
                  title: 'Whose permissions?',
                );
                if (picked != null) {
                  open(WhyPlace(userId: picked, channelId: channel.id));
                }
              },
              icon: person == null
                  ? const Icon(Icons.person_search_outlined)
                  : Avatar(id: person.id, name: person.displayName, size: 24),
              label: Text(person?.displayName ?? 'Choose a person'),
            ),
            SizedBox(
              width: 280,
              child: DropdownButtonFormField<String>(
                key: ValueKey(channel.id),
                initialValue: channel.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Channel'),
                items: [
                  for (final channel in channels)
                    DropdownMenuItem(
                      value: channel.id,
                      child: Text(
                        channel.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) =>
                    open(WhyPlace(userId: userId, channelId: id)),
              ),
            ),
            if (person != null &&
                session.outranks(Subject.person(person.id)) &&
                server.permissions.contains('explain_access'))
              OutlinedButton(
                onPressed: () => ServerNavigation.of(context)(
                  PreviewPlace(Subject.person(person.id)),
                ),
                child: Text('See the channel list as ${person.displayName}'),
              ),
          ],
        ),
        if (person != null)
          Loaded(
            key: ValueKey((person.id, channel.id)),
            load: () => session.api.permissions.reasons(channel.id, person.id),
            version: server.seq,
            builder: (context, reasons, _) =>
                _reasons(context, reasons, channel.id),
          ),
      ],
    );
  }
}
