import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../reactions/emoji.dart';
import '../reactions/reaction_dialogs.dart';
import '../state/session.dart';
import '../stream_details/hover_panel.dart';

/// Opens the emoji to send to a stream, and the switch for seeing them.
class ReactionsButton extends StatelessWidget {
  const ReactionsButton({
    super.key,
    required this.session,
    required this.channelId,
    required this.streamId,
    required this.name,
    this.onHold,
  });

  final Session session;
  final String channelId;
  final String streamId;

  /// Who streams.
  final String name;

  /// Hears whether the panel is open.
  final ValueChanged<bool>? onHold;

  /// As many as fit in one row on a phone too, with the button for more.
  static const _first = ['👍', '❤️', '😂', '👏', '🔥'];

  Future<void> _pick(BuildContext context) async {
    final reactions = session.streamReactions;
    final chosen = await chooseEmoji(
      context,
      title: 'React to the stream',
      own: session.emojiIn(channelId),
      serverName: session.serverNameOf(channelId),
    );
    if (chosen == null) return;
    if (!_first.contains(chosen.emoji)) reactions.picked = chosen;
    reactions.react(streamId, chosen);
  }

  Widget _emoji(ChosenEmoji chosen, EmojiList? own) {
    final custom = own?.byId[chosen.customId];
    return IconButton(
      key: ValueKey(chosen),
      padding: EdgeInsets.zero,
      tooltip: custom?.name ?? emojiName(chosen.emoji) ?? chosen.emoji,
      onPressed: () => session.streamReactions.react(streamId, chosen),
      icon: ExcludeSemantics(
        child: custom == null
            ? Text(chosen.emoji, style: const TextStyle(fontSize: 22))
            : IgnorePointer(child: EmojiPicture(custom, size: 28)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => HoverPanel(
    label: "Reactions to $name's screen",
    icon: Icons.add_reaction_outlined,
    onOpen: onHold,
    builder: (context) => ListenableBuilder(
      listenable: session.streamReactions,
      builder: (context, _) {
        final reactions = session.streamReactions;
        final own = session.emojiIn(channelId);
        final mayReact =
            session.loadedChannel(channelId)?.may('add_reactions') ?? false;
        // One of the server's can be gone since, or the server is another one.
        final picked = switch (reactions.picked) {
          final one? when one.customId == null => one,
          final one? when own?.byId.containsKey(one.customId) ?? false => one,
          _ => null,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (mayReact && reactions.isShown)
              Wrap(
                children: [
                  for (final emoji in _first)
                    _emoji((emoji: emoji, customId: null), own),
                  if (picked != null) _emoji(picked, own),
                  IconButton(
                    tooltip: 'More emoji',
                    onPressed: () => unawaited(_pick(context)),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Show reactions',
                style: TextStyle(fontSize: 15),
              ),
              value: reactions.isShown,
              onChanged: (isShown) => reactions.isShown = isShown,
            ),
          ],
        );
      },
    ),
  );
}
