import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'game_activity.dart';

String playing(GameActivity activity) => 'Playing ${activity.name}';

/// What the game says, a line for each thing.
List<String> linesOf(GameDetails more) => [
  ?more.details,
  if (more.party case (:final size, :final max))
    [?more.state, '$size of $max in the party'].join(', ')
  else
    ?more.state,
];

/// How long someone has played, by this device's clock.
String playedFor(GameActivity activity, {required DateTime now}) {
  final minutes = now.difference(activity.since).inMinutes;
  if (minutes < 1) return 'Just started';
  String count(int number, String unit) =>
      '$number $unit${number == 1 ? '' : 's'}';
  if (minutes < 60) return 'For ${count(minutes, 'minute')}';
  final hours = minutes ~/ 60;
  return minutes % 60 == 0
      ? 'For ${count(hours, 'hour')}'
      : 'For ${count(hours, 'hour')} and ${count(minutes % 60, 'minute')}';
}

/// Everything known about what someone plays.
class ActivityPanel extends StatefulWidget {
  const ActivityPanel({super.key, required this.activity});

  final GameActivity activity;

  @override
  State<ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<ActivityPanel> {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activity = widget.activity;
    final muted = TextStyle(fontSize: 16, color: context.palette.muted);
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(Icons.sports_esports_outlined, color: context.palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  playing(activity),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                for (final line in linesOf(activity.more))
                  Text(line, style: const TextStyle(fontSize: 16)),
                Text(playedFor(activity, now: DateTime.now()), style: muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
