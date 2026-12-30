import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../notifications/notice_text.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'live_follows.dart';

/// Someone who went live while Null9 is in front.
class LiveNews {
  const LiveNews(this.stream, {required this.isNamed});

  final ArrivedMessage stream;

  /// False while others can see the screen.
  final bool isNamed;
}

/// Shows [news] at the top right, over [child]. It never takes the keyboard, so that no
/// Enter that was meant for something else opens a stream.
class LiveCards extends StatelessWidget {
  const LiveCards({
    super.key,
    required this.news,
    required this.onWatch,
    required this.onClose,
    required this.child,
  });

  final ValueListenable<List<LiveNews>> news;
  final void Function(LiveNews news) onWatch;

  /// With [isSeen], the person put it away themselves.
  final void Function(LiveNews news, {required bool isSeen}) onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      SafeArea(
        // Below the bar at the top, which leads everywhere else.
        minimum: const EdgeInsets.fromLTRB(12, 62, 12, 12),
        child: Align(
          alignment: Alignment.topRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: ValueListenableBuilder(
              valueListenable: news,
              builder: (context, all, _) => Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  for (final one in all)
                    LiveCard(
                      key: ObjectKey(one),
                      news: one,
                      onWatch: () => onWatch(one),
                      onClose: ({required isSeen}) =>
                          onClose(one, isSeen: isSeen),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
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
            Semantics(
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
                          isNamed ? liveTitle(stream) : someoneIsLive,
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
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => widget.onClose(isSeen: true),
                  child: const Text('Not now'),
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
