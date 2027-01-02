import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../notifications/notice_text.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'live_follows.dart';

/// Someone who went live while Null9 is in front.
class LiveNews {
  const LiveNews(this.stream, {required this.isNamed, this.isAsked = false});

  final ArrivedMessage stream;

  /// False while others can see the screen.
  final bool isNamed;

  /// Whether the person asked about this stream when it was planned, and may not follow
  /// whoever streams.
  final bool isAsked;

  String get title => isNamed
      ? liveTitle(stream)
      : isAsked
      ? someoneStreams
      : someoneIsLive;
}

/// Shows [news] at the top right, over [child]. It never takes the keyboard, so that no
/// Enter that was meant for something else opens a stream.
class LiveCards extends StatelessWidget {
  const LiveCards({
    super.key,
    required this.news,
    required this.onWatch,
    required this.onClose,
    required this.onRoom,
    this.games = const [],
    required this.child,
  });

  final ValueListenable<List<LiveNews>> news;
  final void Function(LiveNews news) onWatch;

  /// With [isSeen], the person put it away themselves.
  final void Function(LiveNews news, {required bool isSeen}) onClose;

  /// Says whether there is room for a card at all.
  final void Function(bool hasRoom) onRoom;

  /// Cards about games, above those about streams.
  final List<Widget> games;
  final Widget child;

  /// Below the bar at the top, which leads everywhere else.
  static const _top = 62.0;
  static const _gap = 8.0;

  /// Anything narrower is the edge bar beside a game.
  static const _narrowest = 300.0;

  /// How many cards fit in [room], each with the longest text that it can have.
  static int _countIn(double room, TextScaler scaler) {
    final longest = scaler.scale(124) + 72;
    return max(1, (room + _gap) ~/ (longest + _gap));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final hasRoom = box.maxWidth >= _narrowest;
      onRoom(hasRoom);
      // The lower half has the buttons of a call, which nothing may cover.
      final edges = MediaQuery.paddingOf(context);
      final top = _top + edges.top;
      final room = (box.maxHeight - top) / 2;
      return Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (hasRoom)
            Positioned(
              top: top,
              right: 12 + edges.right,
              width: min(400, box.maxWidth - 24 - edges.horizontal),
              child: ValueListenableBuilder(
                valueListenable: news,
                builder: (context, all, _) {
                  final cards = [
                    ...games,
                    for (final one in all)
                      LiveCard(
                        key: ObjectKey(one),
                        news: one,
                        onWatch: () => onWatch(one),
                        onClose: ({required isSeen}) =>
                            onClose(one, isSeen: isSeen),
                      ),
                  ];
                  final fits = _countIn(room, MediaQuery.textScalerOf(context));
                  final count = min(cards.length, fits);
                  // Someone waits for an answer to those about games, so they stay first.
                  final shown = games.length >= count
                      ? games.sublist(games.length - count)
                      : [
                          ...games,
                          ...cards.sublist(
                            cards.length - (count - games.length),
                          ),
                        ];
                  final most = (room - _gap * (count - 1)) / max(1, count);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: _gap,
                    children: [
                      // The newest ones. Another one follows once one of them closes.
                      for (final card in shown)
                        ConstrainedBox(
                          key: card.key,
                          constraints: BoxConstraints(maxHeight: most),
                          child: card,
                        ),
                    ],
                  );
                },
              ),
            ),
        ],
      );
    },
  );
}

class LiveCard extends StatefulWidget {
  const LiveCard({
    super.key,
    required this.news,
    required this.onWatch,
    required this.onClose,
  });

  final LiveNews news;
  final VoidCallback onWatch;
  final void Function({required bool isSeen}) onClose;

  @override
  State<LiveCard> createState() => _LiveCardState();
}

class _LiveCardState extends State<LiveCard> {
  static const _stays = Duration(seconds: 15);

  late final Timer _end;

  @override
  void initState() {
    super.initState();
    _end = Timer(_stays, () => widget.onClose(isSeen: false));
  }

  @override
  void dispose() {
    _end.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final LiveNews(:stream, :isNamed) = widget.news;
    return Material(
      color: palette.panel,
      elevation: 8,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Semantics(
                  container: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      const ExcludeSemantics(child: Icon(liveIcon, size: 22)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text(
                              widget.news.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (isNamed)
                              Text(
                                liveText(stream),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: palette.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                Careful(
                  child: OutlinedButton(
                    onPressed: () => widget.onClose(isSeen: true),
                    child: const Text('Not now'),
                  ),
                ),
                FilledButton.icon(
                  onPressed: widget.onWatch,
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Watch'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
