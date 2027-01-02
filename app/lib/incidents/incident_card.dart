import 'package:material_ui/material_ui.dart';

import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'incident.dart';
import 'incident_news.dart';
import 'incident_parts.dart';

/// Says that something broke, until the person answers. It takes no focus.
class IncidentCard extends StatelessWidget {
  const IncidentCard({
    super.key,
    required this.news,
    required this.onOpen,
    required this.onJoin,
    required this.mayJoin,
  });

  final IncidentNews news;
  final void Function(ToldIncident incident) onOpen;
  final void Function(ToldIncident incident) onJoin;

  /// Whether there is a call that the person can join.
  final bool Function(ToldIncident incident) mayJoin;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: news,
    builder: (context, _) {
      final cards = news.cards;
      final one = cards.lastOrNull;
      if (one == null) return const SizedBox.shrink();
      final palette = context.palette;
      final more = cards.length - 1;
      final isSeen = StreamerScope.maybeOf(context)?.isOn ?? false;
      return Padding(
        padding: palette.notice,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          child: StateCard(
            icon: brokenIcon,
            isLive: true,
            title: isSeen ? brokeOn(one) : one.line,
            text: [
              if (!isSeen) askedBy(one),
              if (more > 0) '$more more broke too.',
            ].join(' '),
            actions: [
              OutlinedButton(onPressed: news.later, child: const Text('Later')),
              OutlinedButton(
                onPressed: () => onOpen(one),
                child: const Text('Open'),
              ),
              if (mayJoin(one))
                FilledButton.icon(
                  onPressed: () => onJoin(one),
                  icon: const Icon(Icons.volume_up_outlined, size: 18),
                  label: const Text('Join voice'),
                ),
            ],
          ),
        ),
      );
    },
  );
}
