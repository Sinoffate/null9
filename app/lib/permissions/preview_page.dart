import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'ranks.dart';

/// The channel list as a role or another person sees it, and what they could do
/// in each channel. It holds nothing that is private to them.
class PreviewPage extends StatelessWidget {
  const PreviewPage({super.key, required this.session, required this.subject});

  final Session session;
  final Subject subject;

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
    final who = subject.isPerson ? name : 'someone with only the role $name';
    return Loaded(
      key: ValueKey(subject),
      load: () => session.api.permissions.preview(server.id, subject),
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
        final role = subject.isPerson ? null : session.roleOf(subject.id);
        final firm = [
          for (final (what, names) in [
            ('Always, in every channel', role?.always),
            ('Never, whatever else allows it', role?.never),
          ])
            if (names != null && names.isNotEmpty)
              '$what: ${session.wordsFor(names, isHere: false).join(', ')}',
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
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
