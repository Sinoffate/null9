import 'package:material_ui/material_ui.dart';

import '../emoji/emoji_page.dart';
import '../state/session.dart';
import '../stickers/stickers_page.dart';
import 'gifs_page.dart';

enum _Kind {
  emoji('Emoji'),
  gifs('GIFs'),
  stickers('Stickers');

  const _Kind(this.label);

  final String label;
}

/// What a server keeps for everyone to put into messages, one kind at a time.
class EmojiAndGifsPage extends StatefulWidget {
  const EmojiAndGifsPage({
    super.key,
    required this.session,
    this.showsStickers = false,
  });

  final Session session;

  /// Whether it opens at the stickers.
  final bool showsStickers;

  @override
  State<EmojiAndGifsPage> createState() => _EmojiAndGifsPageState();
}

class _EmojiAndGifsPageState extends State<EmojiAndGifsPage> {
  late _Kind _kind = widget.showsStickers ? _Kind.stickers : _Kind.emoji;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final serverId = session.serverId;
    final hasEmoji = session.emojiOf(serverId) != null;
    final kinds = [
      if (hasEmoji) ...[_Kind.emoji, _Kind.gifs],
      if (session.stickersOf(serverId) != null) _Kind.stickers,
    ];
    final kind = kinds.contains(_kind) ? _kind : kinds.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<_Kind>(
            showSelectedIcon: false,
            segments: [
              for (final kind in kinds)
                ButtonSegment(value: kind, label: Text(kind.label)),
            ],
            selected: {kind},
            onSelectionChanged: (kinds) => setState(() => _kind = kinds.single),
          ),
        ),
        switch (kind) {
          _Kind.emoji => EmojiPage(session: session),
          _Kind.gifs => GifsPage(session: session),
          _Kind.stickers => StickersPage(session: session),
        },
      ],
    );
  }
}
