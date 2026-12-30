import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../theme/palette.dart';

/// Adds or takes back the person's own reaction.
typedef React = void Function(
  String emoji, {
  required bool reacted,
  String? customId,
});

/// What [reaction] shows: the picture if it is one of [own], the emoji of the server that
/// are still there. Otherwise its text, which is the name for one that is gone.
class ReactionPicture extends StatelessWidget {
  const ReactionPicture(
    this.reaction, {
    super.key,
    required this.own,
    required this.size,
  });

  final Reaction reaction;
  final EmojiList? own;

  /// Of the text.
  final double size;

  @override
  Widget build(BuildContext context) => switch (own?.byId[reaction.customId]) {
    final emoji? => EmojiPicture(emoji, size: size * 1.35),
    null => Text(reaction.emoji, style: TextStyle(fontSize: size)),
  };
}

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
    this.own,
  });

  final List<Reaction> reactions;

  /// The emoji of the server. Null where they are not shown.
  final EmojiList? own;
  final String ownId;

  /// Whether the person may add reactions here. They can always take back their own.
  final bool mayReact;
  final React onReact;
  final VoidCallback onAdd;
  final VoidCallback onShowPeople;

  /// Whether someone removed the emoji from the server, so that nobody can join in.
  bool _isGone(Reaction reaction) =>
      reaction.customId != null &&
      (own?.byId.containsKey(reaction.customId) == false);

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
            key: ValueKey(reaction.customId ?? reaction.emoji),
            reaction: reaction,
            own: own,
            who: whoReacted(reaction, ownId),
            style: reaction.mine
                ? style.copyWith(
                    side: WidgetStatePropertyAll(
                      BorderSide(color: palette.accent, width: 2),
                    ),
                  )
                : style,
            onPressed: reaction.mine || mayReact && !_isGone(reaction)
                ? () => onReact(
                    reaction.emoji,
                    reacted: !reaction.mine,
                    customId: reaction.customId,
                  )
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
    required this.own,
    required this.who,
    required this.style,
    required this.onPressed,
    required this.onShowPeople,
  });

  final Reaction reaction;
  final EmojiList? own;
  final String who;
  final ButtonStyle style;
  final VoidCallback? onPressed;
  final VoidCallback onShowPeople;

  Widget _content() {
    const style = TextStyle(fontSize: 15);
    final Reaction(:emoji, :count) = reaction;
    final custom = own?.byId[reaction.customId];
    if (custom == null) {
      return Text(
        '$emoji $count',
        semanticsLabel: '$emoji $count, from $who',
        style: style,
      );
    }
    return Semantics(
      label: '${custom.name} $count, from $who',
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            ReactionPicture(reaction, own: own, size: 15),
            Text('$count', style: style),
          ],
        ),
      ),
    );
  }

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
          child: _content(),
        ),
      ),
    ),
  );
}
