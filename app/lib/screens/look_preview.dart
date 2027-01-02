import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart';
import '../seasons/season.dart';
import '../seasons/season_art.dart';
import '../theme/backdrop.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'channel_list.dart';
import 'message_tile.dart';

/// A made-up conversation, drawn with the same parts as a real one.
class LookPreview extends StatelessWidget {
  const LookPreview({super.key, this.isSmall = false, this.season});

  /// Whether it stands in a card, one of many.
  final bool isSmall;

  /// What falls behind the messages. Null for nothing.
  final Season? season;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget row(IconData icon, String text, {bool isOpen = false}) => ListButton(
      icon: icon,
      text: text,
      mayCut: true,
      colour: isOpen ? palette.listText : palette.listMuted,
      isBold: isOpen,
      isSelected: isOpen,
      onTap: () {},
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
      child: Text(
        text,
        style: TextStyle(fontSize: 14, color: palette.listMuted),
      ),
    );
    final list = Expanded(
      flex: 2,
      child: ColoredBox(
        color: palette.list,
        child: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(8),
          children: [
            heading('Voice'),
            row(Icons.volume_up_outlined, 'Workshop'),
            row(Icons.volume_up_outlined, 'Lounge'),
            heading('Text'),
            row(Icons.tag, 'netcode', isOpen: true),
            row(Icons.tag, 'releases'),
          ],
        ),
      ),
    );
    final day = DateTime(2026, 1, 1, 14);
    final messages = Expanded(
      flex: 3,
      child: ColoredBox(
        color: palette.main,
        child: Backdrop(
          isSmall: isSmall,
          child: SeasonLayer(
            season: season,
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                for (final (minute, name, text) in const [
                  (2, 'Tess', 'Lost audio for a second when I moved to cable.'),
                  (5, 'Orrin', 'Same here. Try `reconnect.after_ms = 1500`'),
                  (10, 'You', 'No gap beats a short gap.'),
                ])
                  Padding(
                    padding: EdgeInsets.only(bottom: palette.gap),
                    child: MessageFrame(
                      authorId: '${name.length}$name',
                      name: name,
                      time: day.add(Duration(minutes: minute)),
                      children: [
                        MessageBody(text: text, mentionName: (id) => id),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: 'Preview of how the app looks',
      image: true,
      excludeSemantics: true,
      child: ExcludeFocus(
        child: IgnorePointer(
          child: Container(
            clipBehavior: Clip.antiAlias,
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: palette.line),
              borderRadius: palette.corners,
            ),
            decoration: BoxDecoration(borderRadius: palette.corners),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: palette.look.side == ListSide.left
                  ? [list, messages]
                  : [messages, list],
            ),
          ),
        ),
      ),
    );
  }
}
