import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../permissions/role_colour.dart';
import '../reactions/reaction_dialogs.dart';
import '../theme/palette.dart';

/// What stands before the name of a channel in the list. An emoji takes the place of the #
/// of a text channel, but stands after the speaker, which says that a click joins a call.
class ChannelIcon extends StatelessWidget {
  const ChannelIcon({
    super.key,
    required this.kind,
    required this.emoji,
    required this.colour,
  });

  final ChannelKind kind;
  final String? emoji;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final emoji = palette.showsChannelLooks ? this.emoji : null;
    final isVoice = kind == ChannelKind.voice;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        if (isVoice || emoji == null)
          Icon(
            isVoice ? Icons.volume_up_outlined : Icons.tag,
            size: 18,
            color: palette.channelIcon(colour),
          ),
        if (emoji != null)
          SizedBox.square(
            dimension: 18,
            // As wide as an icon, so that the names stay in line.
            // Without the space above and below a line of text, which would make it small.
            child: FittedBox(
              child: Text(emoji, style: const TextStyle(height: 1)),
            ),
          ),
      ],
    );
  }
}

/// The emoji of a channel and the color of its icon, each null for none.
typedef ChannelLook = ({String? emoji, Color? color});

/// Chooses an emoji and a color for a channel, with an example of it in the list.
class ChannelLookPicker extends StatelessWidget {
  const ChannelLookPicker({
    super.key,
    required this.kind,
    required this.name,
    required this.value,
    required this.onChanged,
  });

  final ChannelKind kind;
  final String name;
  final ChannelLook value;
  final ValueChanged<ChannelLook> onChanged;

  Future<void> _chooseEmoji(BuildContext context) async {
    final chosen = await chooseEmoji(context, title: 'Choose an emoji');
    if (chosen != null && context.mounted) {
      onChanged((emoji: chosen.emoji, color: value.color));
    }
  }

  Widget _example(Palette palette) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: palette.list,
      borderRadius: palette.corners,
    ),
    child: Row(
      spacing: 8,
      children: [
        ChannelIcon(kind: kind, emoji: value.emoji, colour: value.color),
        Expanded(
          child: Text(
            name,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, color: palette.listText),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (:emoji, :color) = value;
    final isOther = color != null && !offeredColours.containsValue(color);
    Widget choice(String name, Color? colour) => ColourSwatch(
      name: name,
      colour: colour,
      isPicked: color == colour,
      onTap: () => onChanged((emoji: emoji, color: colour)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _example(palette),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: () => _chooseEmoji(context),
              child: Text(emoji == null ? 'Add an emoji' : 'Change the emoji'),
            ),
            if (emoji != null)
              TextButton(
                onPressed: () => onChanged((emoji: null, color: color)),
                child: const Text('Remove the emoji'),
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const Text('Color of the icon', style: TextStyle(fontSize: 15)),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                choice('No color', null),
                for (final MapEntry(:key, :value) in offeredColours.entries)
                  choice(key, value),
                if (isOther) choice('Another color', color),
              ],
            ),
          ],
        ),
        Muted(
          [
            if (kind == ChannelKind.text && emoji != null && color != null) 'The emoji takes the place of the # sign, so the color does not show.',
            if (!palette.showsChannelLooks) 'You turned these off for yourself, under "Look" in the settings.',
            'Everyone who can see the channel sees this.',
          ].join(' '),
        ),
      ],
    );
  }
}
