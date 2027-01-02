import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// Says everything that is counted for someone who joins in. What is not in here may not be
/// counted: see `statsTerms`.
class StatsTerms extends StatelessWidget {
  const StatsTerms({super.key, this.hasJoined = false});

  final bool hasJoined;

  Widget _part(Palette palette, IconData icon, String title, String text) =>
      MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, size: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        Text(
          hasJoined
              ? 'The server counts this while you are in the stats:'
              : 'This is off until you join in. If you do, the server counts '
                    'from now on:',
          style: const TextStyle(fontSize: 16),
        ),
        _part(
          palette,
          Icons.schedule,
          'Your hours in calls',
          'One total for each month. Only you see your own, and it is part of '
              'the total of the group.',
        ),
        _part(
          palette,
          Icons.sports_esports_outlined,
          'The games you play in calls',
          'Only if you also show which game you play. One total for each '
              'month, without your name. It stays if you leave. Until the '
              'month ends, the server also remembers who played which game, '
              'only to count the players.',
        ),
        _part(
          palette,
          Icons.people_outline,
          'Your name on the longest calls',
          'The server keeps the ten longest calls of each voice channel, with '
              'the month. Those who joined in and can see that channel can '
              'see it.',
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              const Icon(Icons.visibility_off_outlined, size: 20),
              Expanded(
                child: Text(
                  'Apart from those calls, the server does not keep who was '
                  'with whom. It never keeps the days or times. Whoever runs '
                  'the server could look at all of it. Your totals and your '
                  'name on calls are deleted after a year, or when you leave.',
                  style: TextStyle(fontSize: 15, color: palette.text),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Joins in the stats of a server, and says if that does not work.
class JoinStatsButton extends StatefulWidget {
  const JoinStatsButton({
    super.key,
    required this.session,
    required this.serverId,
    this.onJoined,
    this.isWide = false,
    this.beside,
  });

  final Session session;
  final String serverId;
  final VoidCallback? onJoined;

  /// Whether the button takes the whole width.
  final bool isWide;
  final Widget? beside;

  @override
  State<JoinStatsButton> createState() => _JoinStatsButtonState();
}

class _JoinStatsButtonState extends State<JoinStatsButton> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _join() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.stats.join(widget.serverId);
      if (mounted) widget.onJoined?.call();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final button = FilledButton(
      onPressed: _isBusy ? null : () => unawaited(_join()),
      child: const Text('Join in'),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (_problem case final problem?) Problem(problem),
        if (widget.isWide)
          button
        else
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [button, ?widget.beside],
          ),
      ],
    );
  }
}

/// Shows what is counted in a window. With [asks], someone can join in there.
Future<void> showStatsTerms(
  BuildContext context,
  Session session,
  String serverId, {
  required bool asks,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text('What is counted', style: windowTitle(context)),
    content: SizedBox(
      width: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 18,
        children: [
          StatsTerms(hasJoined: !asks),
          if (asks)
            JoinStatsButton(
              session: session,
              serverId: serverId,
              onJoined: () => Navigator.pop(context),
              beside: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Not now'),
              ),
            ),
        ],
      ),
    ),
    actions: [
      if (!asks)
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
    ],
  ),
);

/// Asks whether to leave the stats, and does it.
Future<void> leaveStats(
  BuildContext context,
  Session session,
  String serverId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Leave the stats?'),
      content: const SizedBox(
        width: 420,
        child: Text(
          "Your totals are deleted, and your name goes off the longest calls. "
          "The hours of games stay in the group's numbers, without your name.",
          style: TextStyle(fontSize: 16),
        ),
      ),
      actionsOverflowButtonSpacing: 8,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Stay'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Leave and delete'),
        ),
      ],
    ),
  );
  if (isSure != true) return;
  try {
    await session.stats.leave(serverId);
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
  }
}
