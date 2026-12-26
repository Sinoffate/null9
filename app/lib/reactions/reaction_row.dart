import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme/palette.dart';

/// Adds or takes back the person's own reaction.
typedef React = void Function(String emoji, {required bool reacted});

/// Who reacted, as in "You, Ben and 3 others".
String whoReacted(Reaction reaction, String ownId) {
  final others = [
    for (final person in reaction.people)
      if (person.id != ownId) person.name,
  ];
  final names = [if (reaction.mine) 'You', ...others];
  // The server names at most ten, so this never gets long.
  final shown = names.length == reaction.count ? names : names.take(9).toList();
  final rest = reaction.count - shown.length;
  if (rest > 0) shown.add(rest == 1 ? '1 other' : '$rest others');
  if (shown.length < 2) return shown.join();
  final last = shown.removeLast();
  return '${shown.join(', ')} and $last';
}

/// The reactions under a message. Pressing one joins in, or takes it back.
class ReactionRow extends StatelessWidget {
  const ReactionRow({
    super.key,
    required this.reactions,
    required this.ownId,
    required this.mayReact,
    required this.onReact,
    required this.onAdd,
    required this.onShowPeople,
  });

  final List<Reaction> reactions;
  final String ownId;

  /// Whether the person may add reactions here. They can always take back their own.
  final bool mayReact;
  final React onReact;
  final VoidCallback onAdd;
  final VoidCallback onShowPeople;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = OutlinedButton.styleFrom(
      backgroundColor: palette.panel,
      disabledForegroundColor: palette.text,
      side: BorderSide(color: palette.line),
      minimumSize: const Size(44, 36),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final reaction in reactions)
          _Reaction(
            key: ValueKey(reaction.emoji),
            reaction: reaction,
            who: whoReacted(reaction, ownId),
            style: reaction.mine
                ? style.copyWith(
                    side: WidgetStatePropertyAll(
                      BorderSide(color: palette.accent, width: 2),
                    ),
                  )
                : style,
            onPressed: mayReact || reaction.mine
                ? () => onReact(reaction.emoji, reacted: !reaction.mine)
                : null,
            onShowPeople: onShowPeople,
          ),
        if (mayReact)
          OutlinedButton(
            style: style,
            onPressed: onAdd,
            child: Icon(
              Icons.add_reaction_outlined,
              size: 18,
              color: palette.muted,
              semanticLabel: 'Add a reaction',
            ),
          ),
      ],
    );
  }
}

class _Reaction extends StatelessWidget {
  const _Reaction({
    super.key,
    required this.reaction,
    required this.who,
    required this.style,
    required this.onPressed,
    required this.onShowPeople,
  });

  final Reaction reaction;
  final String who;
  final ButtonStyle style;
  final VoidCallback? onPressed;
  final VoidCallback onShowPeople;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: who,
    // Holding it down shows everyone instead.
    triggerMode: TooltipTriggerMode.manual,
    excludeFromSemantics: true,
    child: MergeSemantics(
      child: Semantics(
        toggled: reaction.mine,
        child: OutlinedButton(
          style: style,
          onPressed: onPressed,
          onLongPress: onShowPeople,
          child: Text(
            '${reaction.emoji} ${reaction.count}',
            semanticsLabel: '${reaction.emoji} ${reaction.count}, from $who',
            style: const TextStyle(fontSize: 15),
          ),
        ),
      ),
    ),
  );
}
