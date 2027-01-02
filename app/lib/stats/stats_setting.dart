import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import 'stats_terms.dart';

/// Whether this person is in the stats, with a switch for each server that has them. Shows
/// nothing if none has.
class StatsSetting extends StatefulWidget {
  const StatsSetting({super.key, required this.session});

  final Session session;

  @override
  State<StatsSetting> createState() => _StatsSettingState();
}

class _StatsSettingState extends State<StatsSetting> {
  @override
  void initState() {
    super.initState();
    for (final server in widget.session.serversWithStats) {
      unawaited(widget.session.stats.load(server.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final stats = session.stats;
    return ListenableBuilder(
      listenable: Listenable.merge([session, stats]),
      builder: (context, _) {
        final servers = session.serversWithStats;
        if (servers.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final server in servers)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Count me in the stats'),
                subtitle: Text(switch ((
                  stats.hasJoined(server.id),
                  stats.problemOf(server.id),
                )) {
                  (null, final problem?) =>
                    'In ${server.name}. ${problem.message}',
                  _ =>
                    'In ${server.name}. Your hours in calls, the games you '
                        'play there, and your name on the longest calls. You '
                        'see all that is counted before this turns on.',
                }),
                value: stats.hasJoined(server.id) ?? false,
                onChanged: stats.hasJoined(server.id) == null
                    ? null
                    : (isOn) => unawaited(
                        isOn
                            ? showStatsTerms(
                                context,
                                session,
                                server.id,
                                asks: true,
                              )
                            : leaveStats(context, session, server.id),
                      ),
              ),
            const SizedBox(height: 28),
          ],
        );
      },
    );
  }
}
