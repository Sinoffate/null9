import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../files/picture_motion.dart';
import '../permissions/parts.dart' show problemText;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'sticker_news.dart';
import 'sticker_picture.dart';

/// Says that someone made a sticker from a picture of this person, until they answer.
class StickerNewsCard extends StatefulWidget {
  const StickerNewsCard({super.key, required this.session, required this.news});

  final Session session;
  final StickerNews news;

  @override
  State<StickerNewsCard> createState() => _StickerNewsCardState();
}

class _StickerNewsCardState extends State<StickerNewsCard> {
  bool _isBusy = false;

  Future<void> _answer(Future<void> Function() action, {String? done}) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      await action();
      if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(problemText(widget.session, error))),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Widget _card(BuildContext context, StickerFromYours sticker, int more) {
    final palette = context.palette;
    final news = widget.news;
    String safe(String text) => StreamerScope.safeText(context, text);
    return Padding(
      padding: palette.notice,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.panel,
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              if (FileSettings.loadsPictures(context))
                SizedBox.square(
                  dimension: 72,
                  child: PictureMotionControl(
                    builder: (_, _) => Image(
                      image: StickerPicture(
                        widget.session,
                        sticker.id,
                        maxSide: (72 * MediaQuery.devicePixelRatioOf(context))
                            .round(),
                      ),
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Text(
                      safe(sticker.name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${safe(sticker.byName)} made a sticker from your picture. '
                      'Everyone on ${news.serverNameOf(sticker)} can send it.',
                    ),
                    if (more > 0)
                      Text(
                        more == 1
                            ? 'There is one more.'
                            : 'There are $more more.',
                        style: TextStyle(color: palette.muted),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => unawaited(
                                    _answer(
                                      () => news.takeBack(sticker),
                                      done: 'The sticker is gone for everyone.',
                                    ),
                                  ),
                            child: const Text('Take it back'),
                          ),
                          FilledButton(
                            onPressed: _isBusy
                                ? null
                                : () => unawaited(
                                    _answer(() => news.fine(sticker)),
                                  ),
                            child: const Text('Fine'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.news,
    builder: (context, _) {
      final cards = widget.news.cards;
      return cards.isEmpty
          ? const SizedBox.shrink()
          : _card(context, cards.last, cards.length - 1);
    },
  );
}
