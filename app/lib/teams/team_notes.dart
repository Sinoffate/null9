import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show attempt;
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'team_models.dart';
import 'team_parts.dart';

/// Stands above a call that is split, and brings everyone back. Only for those who may.
class SplitStrip extends StatelessWidget {
  const SplitStrip({super.key, required this.session, required this.channel});

  final Session session;

  /// The first channel or that of a team.
  final Channel channel;

  static bool isShown(Session session, Channel channel) =>
      _shownOf(session, channel) != null;

  static SplitChannelNow? _shownOf(Session session, Channel channel) {
    final around = session.teams.around(channel);
    if (around == null || !around.channel.may('move_members')) return null;
    final (channel: first, :split) = around;
    if (split.isEnding && split.waiting.isEmpty) return null;
    return (first: first, split: split);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shownOf(session, channel);
    if (shown == null) return const SizedBox.shrink();
    final (:first, :split) = shown;
    String names(Iterable<String> ids) => namesInWords([
      for (final id in ids)
        id == session.account.id ? 'You' : session.nameOf(id),
    ]);
    final staying = [
      for (final id in session.callers(first.id).keys)
        if (!split.waiting.contains(id)) id,
    ];
    final isOneOther =
        staying.length == 1 && staying.first != session.account.id;
    final count = split.teams.length;
    return _Strip(
      icon: Icons.people_outline,
      title: split.isEnding
          ? 'Everyone comes back to ${first.name}'
          : '${first.name} is split into $count '
                '${count == 1 ? 'team' : 'teams'}',
      text: [
        if (split.waiting.isNotEmpty)
          '${names(split.waiting)} '
              '${split.waiting.length == 1 ? 'has' : 'have'} not answered yet.',
        if (staying.isNotEmpty && !split.isEnding)
          '${names(staying)} ${isOneOther ? 'stays' : 'stay'} in '
              '${first.name}.',
      ].join(' '),
      action: split.isEnding
          ? null
          : FilledButton.icon(
              onPressed: () => attempt(
                context,
                session,
                () => session.teams.bringBack(first),
              ),
              icon: const Icon(Icons.home_outlined, size: 18),
              label: const Text('Bring everyone back'),
            ),
    );
  }
}

typedef SplitChannelNow = ({Channel first, SplitNow split});

/// The teams that someone shows, and what came of a split. In every interface.
class TeamNotes extends StatelessWidget {
  const TeamNotes({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final teams = session.teams;
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (teams.news case (:final title, :final text)?)
          Padding(
            padding: palette.notice,
            child: _Strip(
              icon: Icons.home_outlined,
              title: title,
              text: text,
              onClose: teams.dismissNews,
              closeTooltip: 'Close this message',
            ),
          ),
        if (teams.shown != null)
          Padding(
            padding: palette.notice,
            child: _Shown(session: session),
          ),
      ],
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
    this.onClose,
    this.closeTooltip,
  });

  final IconData icon;
  final String title;

  /// Can be empty.
  final String text;
  final Widget? action;
  final VoidCallback? onClose;
  final String? closeTooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        spacing: 14,
        children: [
          Icon(icon, size: 22, color: palette.text),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (text.isNotEmpty)
                  Text(
                    text,
                    style: TextStyle(fontSize: 15, color: palette.muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final isNarrow = box.maxWidth < 560 || hasLargeText(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                spacing: 14,
                children: [
                  Expanded(child: words),
                  if (!isNarrow) ?action,
                  if (onClose case final close?)
                    IconButton(
                      tooltip: closeTooltip,
                      onPressed: close,
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              if (isNarrow) ?action,
            ],
          );
        },
      ),
    );
  }
}

class _Shown extends StatelessWidget {
  const _Shown({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final shown = session.teams.shown!;
    final palette = context.palette;
    final isMine = shown.by == session.account.id;
    final by = isMine
        ? 'you'
        : session.nameOf(shown.by, serverId: session.callServerId);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    'Teams from $by',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: isMine
                    ? 'Close the teams for everyone'
                    : 'Close the teams',
                onPressed: session.teams.closeShown,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          TeamColumns(
            isNarrow: MediaQuery.sizeOf(context).width < phoneWidth,
            perRow: 4,
            children: [
              for (final team in shown.teams)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.main,
                    borderRadius: palette.corners,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Text(
                        team.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      for (final id in team.people)
                        TeamName(session: session, id: id),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
