import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/models.dart';
import '../permissions/parts.dart';
import '../permissions/role_colour.dart';
import '../reactions/reaction_dialogs.dart';
import '../state/session.dart';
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

/// Has the person choose an emoji and a color for [channel].
Future<void> showChannelLook(
  BuildContext context,
  Session session,
  Channel channel,
) => showDialog<void>(
  context: context,
  builder: (_) => _LookDialog(session: session, channel: channel),
);

class _LookDialog extends StatefulWidget {
  const _LookDialog({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_LookDialog> createState() => _LookDialogState();
}

class _LookDialogState extends State<_LookDialog> {
  late String? _emoji = widget.channel.emoji;
  late Color? _colour = widget.channel.color;

  Future<void> _chooseEmoji() async {
    final emoji = await chooseEmoji(context, title: 'Choose an emoji');
    if (emoji != null && mounted) setState(() => _emoji = emoji);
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
        ChannelIcon(kind: widget.channel.kind, emoji: _emoji, colour: _colour),
        Expanded(
          child: Text(
            widget.channel.name,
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
    final isOther = _colour != null && !offeredColours.containsValue(_colour);
    Widget choice(String name, Color? colour) => ColourSwatch(
      name: name,
      colour: colour,
      isPicked: _colour == colour,
      onTap: () => setState(() => _colour = colour),
    );
    return ActionDialog(
      session: widget.session,
      title: 'Change the look of ${widget.channel.name}',
      action: 'Save',
      onAction: () async {
        await widget.session.api.permissions.saveChannel(
          widget.channel.id,
          ChannelChange(look: (emoji: _emoji, color: _colour)),
        );
        await widget.session.reload();
      },
      children: [
        _example(palette),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: _chooseEmoji,
              child: Text(_emoji == null ? 'Add an emoji' : 'Change the emoji'),
            ),
            if (_emoji != null)
              TextButton(
                onPressed: () => setState(() => _emoji = null),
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
                if (isOther) choice('Another color', _colour),
              ],
            ),
          ],
        ),
        Muted(
          [
            if (widget.channel.kind == ChannelKind.text &&
                _emoji != null &&
                _colour != null)
              'The emoji takes the place of the # sign, so the color does not show.',
            if (!palette.showsChannelLooks) 'You turned these off for yourself, under "Look" in the settings.',
            'Everyone who can see the channel sees this.',
          ].join(' '),
        ),
      ],
    );
  }
}
