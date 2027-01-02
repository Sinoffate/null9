import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'channels_page.dart' show PlaceName;
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'place_roles.dart';
import 'ranks.dart';

/// The channel list as a role or another person sees it, and what they could do
/// in each channel. It holds nothing that is private to them.
class PreviewPage extends StatelessWidget {
  const PreviewPage({
    super.key,
    required this.session,
    required this.subject,
    this.heldIn,
  });

  final Session session;
  final Subject subject;

  /// For a role, as if someone held it only there.
  final Place? heldIn;

  Widget _where(BuildContext context, Place? chosen) => Align(
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: 320,
      child: DropdownButtonFormField<Place?>(
        key: ValueKey(chosen),
        initialValue: chosen,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'As if held'),
        items: [
          const DropdownMenuItem(
            value: null,
            child: Text('In the whole server'),
          ),
          for (final place in session.visiblePlaces)
            DropdownMenuItem(value: place, child: PlaceName(session, place)),
        ],
        onChanged: (place) =>
            ServerNavigation.of(context)(PreviewPlace(subject, heldIn: place)),
      ),
    ),
  );

  Widget _channel(BuildContext context, Channel channel, Set<String> may) {
    final can = [
      for (final permission
          in session.permissionRows.forPlace(channel.kind).each)
        if (permission.name != 'view_channel' && may.contains(permission.name))
          permission.here,
    ];
    return PermissionRow(
      title: channel.name,
      detail: can.isEmpty ? 'Can only see it' : can.join(', '),
      keepsBeside: true,
      control: Icon(
        channel.kind == ChannelKind.voice
            ? Icons.volume_up_outlined
            : Icons.tag,
        color: context.palette.muted,
        semanticLabel: channel.kind == ChannelKind.voice
            ? 'Voice channel'
            : 'Text channel',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    final name = session.nameOfSubject(subject);
    final heldIn = session.visiblePlaces.contains(this.heldIn)
        ? this.heldIn
        : null;
    final who = subject.isPerson
        ? name
        : 'someone with only the role $name'
              '${heldIn == null ? '' : ', only in ${session.whereText(heldIn)},'}';
    final role = subject.isPerson ? null : session.roleOf(subject.id);
    final canBeHeldInPlaces =
        server.knowsPlaceRoles && role != null && !role.isEveryone;
    return Loaded(
      key: ValueKey((subject, heldIn)),
      load: () =>
          session.api.permissions.preview(server.id, subject, heldIn: heldIn),
      version: server.seq,
      builder: (context, preview, _) {
        final seen = preview.channels;
        List<Channel> shown(String? groupId) => [
          for (final kind in const [ChannelKind.voice, ChannelKind.text])
            for (final channel in server.channels)
              if (channel.kind == kind &&
                  channel.groupId == groupId &&
                  seen.containsKey(channel.id))
                channel,
        ];
        final hidden = [
          for (final channel in server.channels)
            if (!seen.containsKey(channel.id)) channel.name,
        ];
        final everywhere = session.wordsFor(preview.permissions, isHere: false);
        final limits = limitsText(preview.limits);
        final firm = [
          for (final (what, names) in [
            ('Always, in every channel', role?.always),
            ('Never, whatever else allows it', role?.never),
          ])
            if (heldIn == null && names != null && names.isNotEmpty)
              '$what: ${session.wordsFor(names, isHere: false).join(', ')}',
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            if (canBeHeldInPlaces) _where(context, heldIn),
            Note(
              icon: Icons.visibility_outlined,
              text: [
                'This is what $who can see and do.',
                if (hidden.isNotEmpty) 'Hidden from them: ${listed(hidden)}.',
              ].join(' '),
            ),
            for (final (title, channels) in [
              ('Channels', shown(null)),
              for (final group in server.groups)
                (session.pathOf(group), shown(group.id)),
            ])
              if (channels.isNotEmpty)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionTitle(title),
                    for (final channel in channels)
                      _channel(context, channel, seen[channel.id]!),
                  ],
                ),
            const SectionTitle('In the whole server'),
            Text(
              everywhere.isEmpty ? 'Nothing' : everywhere.join(', '),
              style: const TextStyle(fontSize: 16),
            ),
            if (firm.isNotEmpty) ...[
              const SectionTitle('Always and never'),
              Text(firm.join('\n'), style: const TextStyle(fontSize: 16)),
            ],
            if (heldIn == null &&
                (preview.ownOnly.isNotEmpty ||
                    preview.handsOut.isNotEmpty)) ...[
              const SectionTitle('Giving to others'),
              Text(
                [
                  if (preview.ownOnly.isNotEmpty)
                    'Not to give to others: '
                        '${session.wordsFor(preview.ownOnly, isHere: false).join(', ')}',
                  if (preview.handsOut.isNotEmpty)
                    'Can hand out: '
                        '${listed(preview.handsOut.map(session.roleName))}',
                ].join('\n'),
                style: const TextStyle(fontSize: 16),
              ),
            ],
            if (limits.isNotEmpty) ...[
              const SectionTitle('Limits'),
              Text(limits.join('\n'), style: const TextStyle(fontSize: 16)),
            ],
          ],
        );
      },
    );
  }
}
