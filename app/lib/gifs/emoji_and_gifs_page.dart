import 'package:material_ui/material_ui.dart';

import '../emoji/emoji_page.dart';
import '../state/session.dart';
import 'gifs_page.dart';

enum _Kind { emoji, gifs }

/// What a server keeps for everyone to put into messages, one kind at a time.
class EmojiAndGifsPage extends StatefulWidget {
  const EmojiAndGifsPage({super.key, required this.session});

  final Session session;

  @override
  State<EmojiAndGifsPage> createState() => _EmojiAndGifsPageState();
}

class _EmojiAndGifsPageState extends State<EmojiAndGifsPage> {
  _Kind _kind = _Kind.emoji;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<_Kind>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: _Kind.emoji, label: Text('Emoji')),
            ButtonSegment(value: _Kind.gifs, label: Text('GIFs')),
          ],
          selected: {_kind},
          onSelectionChanged: (kinds) => setState(() => _kind = kinds.single),
        ),
      ),
      switch (_kind) {
        _Kind.emoji => EmojiPage(session: widget.session),
        _Kind.gifs => GifsPage(session: widget.session),
      },
    ],
  );
}
