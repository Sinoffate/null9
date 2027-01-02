import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_settings.dart';
import '../files/outgoing_file.dart';
import '../gifs/gif_chooser.dart';
import '../reactions/reaction_dialogs.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'sticker_chooser.dart';

/// What someone chose behind the emoji button.
sealed class Inserted {
  const Inserted();
}

class InsertedEmoji extends Inserted {
  const InsertedEmoji(this.emoji);

  final String emoji;
}

class InsertedGif extends Inserted {
  const InsertedGif(this.gif);

  final ServerGif gif;
}

class InsertedSticker extends Inserted {
  const InsertedSticker(this.sticker);

  final OutgoingFile sticker;
}

/// They want to make a sticker for this server instead.
class WantsSticker extends Inserted {
  const WantsSticker(this.serverId);

  final String serverId;
}

enum _Tab {
  emoji('Emoji'),
  gifs('GIFs'),
  stickers('Stickers');

  const _Tab(this.label);

  final String label;

  /// Where the settings keep the one that was open last.
  static const choice = 'insert.tab';
}

/// Has the person choose an emoji, a GIF or a sticker for a message. Answers null if they closed
/// it.
Future<Inserted?> showInsertWindow(
  BuildContext context,
  Session session, {
  required String serverId,
  required EmojiList? own,
  required bool isPrivate,
  required bool hasGifs,
  required bool addsToMessage,
}) {
  final window = _InsertWindow(
    session: session,
    serverId: serverId,
    own: own,
    isPrivate: isPrivate,
    hasGifs: hasGifs,
    addsToMessage: addsToMessage,
  );
  if (defaultTargetPlatform == TargetPlatform.android) {
    return showModalBottomSheet<Inserted>(
      context: context,
      backgroundColor: context.palette.panel,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Padding(
        // Above the keyboard, for the search.
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.62,
          child: window,
        ),
      ),
    );
  }
  return showDialog<Inserted>(
    context: context,
    builder: (_) => Dialog(
      // Above the button that opened it.
      alignment: Alignment.bottomRight,
      insetPadding: const EdgeInsets.fromLTRB(24, 24, 24, 72),
      child: SizedBox(width: 400, height: 500, child: window),
    ),
  );
}

class _InsertWindow extends StatefulWidget {
  const _InsertWindow({
    required this.session,
    required this.serverId,
    required this.own,
    required this.isPrivate,
    required this.hasGifs,
    required this.addsToMessage,
  });

  final Session session;
  final String serverId;
  final EmojiList? own;
  final bool isPrivate;
  final bool hasGifs;
  final bool addsToMessage;

  @override
  State<_InsertWindow> createState() => _InsertWindowState();
}

class _InsertWindowState extends State<_InsertWindow>
    with SingleTickerProviderStateMixin {
  late final List<_Tab> _tabs = [
    _Tab.emoji,
    if (widget.hasGifs) _Tab.gifs,
    _Tab.stickers,
  ];
  TabController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final last = FileSettings.of(context)?.choice<String>(_Tab.choice);
    _controller = TabController(
      length: _tabs.length,
      initialIndex: _tabs
          .indexWhere((tab) => tab.name == last)
          .clamp(0, _tabs.length - 1),
      vsync: this,
    )..addListener(_onTab);
  }

  void _onTab() {
    final tab = _tabs[_controller!.index];
    final settings = FileSettings.of(context);
    if (settings?.choice<String>(_Tab.choice) != tab.name) {
      settings?.setChoice(_Tab.choice, tab.name);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _answer(Inserted inserted) => Navigator.pop(context, inserted);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          children: [
            Expanded(
              child: TabBar(
                controller: _controller,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final tab in _tabs) Tab(text: tab.label)],
              ),
            ),
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        Expanded(
          child: switch (_tabs[_controller!.index]) {
            _Tab.emoji => EmojiChooser(
              own: widget.own,
              serverName: widget.session.server?.name,
              onChosen: (chosen) => _answer(InsertedEmoji(chosen.emoji)),
            ),
            _Tab.gifs => GifChooser(
              widget.session,
              widget.serverId,
              fromAnyServer: widget.isPrivate,
              onChosen: (gif) => _answer(InsertedGif(gif)),
            ),
            _Tab.stickers => StickerChooser(
              widget.session,
              widget.serverId,
              isPrivate: widget.isPrivate,
              addsToMessage: widget.addsToMessage,
              onChosen: (sticker) => _answer(InsertedSticker(sticker)),
              onMake: (serverId) => _answer(WantsSticker(serverId)),
            ),
          },
        ),
      ],
    ),
  );
}
