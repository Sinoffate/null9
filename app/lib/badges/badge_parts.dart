import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../permissions/parts.dart';
import '../reactions/reaction_dialogs.dart' show ChosenEmoji;
import '../theme/palette.dart';
import 'badge_api.dart';

const badgeIcon = Icons.workspace_premium_outlined;

/// The emoji of a badge. Its name says more to a screen reader. One of the server that was
/// removed shows its name between colons.
class BadgeSymbol extends StatelessWidget {
  const BadgeSymbol(
    this.symbol, {
    super.key,
    required this.own,
    this.size = 20,
  });

  final ChosenEmoji symbol;

  /// The emoji of the server.
  final EmojiList? own;

  /// Of the text.
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: switch ((symbol.customId, own?.byId[symbol.customId])) {
      (_, final emoji?) => EmojiPicture(emoji, size: size * 1.35),
      (null, _) => Text(
        symbol.emoji,
        style: TextStyle(fontSize: size, height: 1.2),
      ),
      _ => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 96),
        child: Text(
          symbol.emoji,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ),
    },
  );
}

/// What someone was given a badge for, by whom and when, with [actions] below.
class BadgeCard extends StatelessWidget {
  const BadgeCard(
    this.badge, {
    super.key,
    required this.own,
    this.actions = const [],
  });

  final GivenBadge badge;
  final EmojiList? own;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final day = MaterialLocalizations.of(context)
        .formatShortDate(badge.givenAt);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: palette.corners,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          BadgeSymbol(badge.symbol, own: own, size: 32),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  badge.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(badge.reason, style: const TextStyle(fontSize: 16)),
                Muted(switch (badge.givenByName) {
                  final name? => 'From $name, $day',
                  null => day,
                }),
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 8, runSpacing: 8, children: actions),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
