import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'stats_parts.dart';

/// The games of a month with their hours, as bars.
class MostPlayed extends StatelessWidget {
  const MostPlayed({
    super.key,
    required this.games,
    required this.month,
    required this.onChange,
  });

  final List<PlayedGame> games;

  /// Such as "December".
  final String month;

  /// Opens the setting for it. Null if nothing says that this computer's games are left out.
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final most = games.fold(10, (most, game) => max(most, game.hours));
    return StatsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatsHeading('Most played', detail: 'Hours in $month'),
          if (games.isEmpty)
            Text(
              'A game shows here once three people have played it in a month.',
              style: muted,
            ),
          for (final game in games) _Bar(game: game, most: most),
          if (onChange != null) ...[
            const Divider(height: 21),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text('Games on this computer are not counted.', style: muted),
                TextButton(
                  onPressed: onChange,
                  child: const Text('Change this…'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.game, required this.most});

  final PlayedGame game;

  /// The hours that get the longest bar.
  final int most;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isLittle = game.hours == 0;
    final shown = StreamerScope.safeText(context, game.name);
    final name = Text(
      shown,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 16),
    );
    final bar = LayoutBuilder(
      builder: (context, box) {
        final forNumber = MediaQuery.textScalerOf(context).scale(96);
        final room = max(0.0, box.maxWidth - forNumber);
        return Row(
          spacing: 10,
          children: [
            Container(
              // Nobody knows how many hours under 10 are, so it is half of that.
              width: room * (isLittle ? 5 : game.hours) / most,
              height: 12,
              decoration: BoxDecoration(
                // The accent, but easy to see on every background.
                color: palette.warning,
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(3),
                ),
              ),
            ),
            Flexible(
              child: Text(
                isLittle ? 'under 10 h' : '${game.hours} h',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );
    return Semantics(
      container: true,
      label: '$shown, ${isLittle ? 'under 10' : 'about ${game.hours}'} hours',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: hasLargeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [name, bar],
              )
            : Row(
                spacing: 12,
                children: [
                  Expanded(flex: 4, child: name),
                  Expanded(flex: 5, child: bar),
                ],
              ),
      ),
    );
  }
}
