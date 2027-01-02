import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../pointing/pointing_notice.dart';
import '../state/session.dart';
import '../stream_windows/stream_picture.dart';
import '../stream_windows/stream_stage.dart' show StreamView;
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import 'only_sound.dart';
import 'parts.dart';
import '../state/streams.dart' show streamTitle;
import 'watched_share_source.dart';
import 'watching_view.dart';

const _gap = 12.0;

/// A picture less wide than this shows too little and has no room for its name beside the
/// buttons, so the page scrolls instead.
const _leastWidth = 300.0;

/// How many columns make the pictures of [count] shares the largest in [room], and how wide
/// a tile is then. Each has [above] over its picture.
@visibleForTesting
({int columns, double width}) fitTiles(
  int count,
  Size room, {
  required double above,
}) {
  var best = (columns: 1, width: 0.0);
  for (var columns = 1; columns <= count; columns++) {
    final rows = (count / columns).ceil();
    final height = (room.height - _gap * (rows - 1)) / rows - above;
    final width = min(
      (room.width - _gap * (columns - 1)) / columns,
      height * 16 / 9,
    );
    if (width > best.width) best = (columns: columns, width: width);
  }
  if (best.width >= _leastWidth) return best;
  final columns = ((room.width + _gap) / (_leastWidth + _gap)).floor().clamp(
    1,
    count,
  );
  return (
    columns: columns,
    width: (room.width - _gap * (columns - 1)) / columns,
  );
}

/// All shares that this person watches at once, each as large as the others. They stay in
/// the order in which they were opened.
class WatchedTiles extends StatelessWidget {
  const WatchedTiles({
    super.key,
    required this.session,
    required this.shares,
    required this.onLarge,
    this.onBack,
  });

  final Session session;
  final List<WatchedShare> shares;

  /// Called to see one of them large.
  final void Function(WatchedShare share) onLarge;

  /// Leads back to the channels on a phone.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final windows = StreamWindows.maybeOf(context);
    final isPhone = onBack != null;
    final here = <WatchedShare>[];
    final elsewhere = <(WatchedShare, WatchedShareSource)>[];
    final onlySound = [
      for (final share in shares)
        if (share.isOnlySound) share,
    ];
    for (final share in shares) {
      if (share.isOnlySound) continue;
      final source = WatchedShareSource(session, share);
      if (windows?.isOpen(source) ?? false) {
        elsewhere.add((share, source));
      } else {
        here.add(share);
      }
    }
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final barHeight = isTouch ? 48.0 : 40.0;
    Widget tiles(double width) => Wrap(
      alignment: WrapAlignment.center,
      spacing: _gap,
      runSpacing: _gap,
      children: [
        for (final share in here)
          SizedBox(
            key: ValueKey(share.id),
            width: width,
            child: _Tile(
              session: session,
              share: share,
              barHeight: barHeight,
              onLarge: () => onLarge(share),
            ),
          ),
      ],
    );
    final above = [
      Container(
        constraints: BoxConstraints(minHeight: context.palette.headerHeight),
        padding: EdgeInsets.fromLTRB(
          isPhone ? 8 : context.palette.inset,
          2,
          12,
          2,
        ),
        child: Row(
          children: [
            if (onBack case final onBack?)
              IconButton(
                tooltip: 'Back',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'Shared screens',
                  style: context.palette.heading(context.palette.titleSize),
                ),
              ),
            ),
          ],
        ),
      ),
      for (final (share, source) in elsewhere)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Note(
            icon: Icons.open_in_new,
            text: '${screenOf(share)} is open in its own window',
            action: OutlinedButton(
              onPressed: () => windows!.close(source),
              child: Text(
                'Show it here',
                semanticsLabel: 'Show ${screenOf(share)} here',
              ),
            ),
          ),
        ),
      for (final share in onlySound)
        Padding(
          key: ValueKey(share.id),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: OnlySoundLine(session: session, share: share),
        ),
    ];
    const inset = EdgeInsets.fromLTRB(16, 0, 16, 16);
    // Large text leaves no room for the pictures, so all of it scrolls.
    if (hasLargeText(context)) {
      return ListView(
        children: [
          ...above,
          Padding(padding: inset, child: tiles(double.infinity)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...above,
        Expanded(
          child: Padding(
            padding: inset,
            child: LayoutBuilder(
              builder: (context, box) {
                final fit = fitTiles(
                  max(1, here.length),
                  box.biggest,
                  above: barHeight,
                );
                return Center(
                  child: SingleChildScrollView(
                    // So that rounding never moves one to the next row.
                    child: tiles(fit.width.floorToDouble()),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// The edge around a picture, and what is behind it.
class _Frame extends StatelessWidget {
  const _Frame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.palette.code,
      border: Border.all(color: context.palette.line),
      borderRadius: context.palette.corners,
    ),
    child: child,
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.session,
    required this.share,
    required this.barHeight,
    required this.onLarge,
  });

  final Session session;
  final WatchedShare share;
  final double barHeight;
  final VoidCallback onLarge;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = screenOf(share);
    final channel = session.loadedChannel(share.channelId);
    final stream = session.streams.find(share.streamId ?? '');
    final about = [
      if (stream != null) streamTitle(stream),
      if (channel != null) 'in ${channel.name}',
    ].join(' ');
    final title = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(
            text: '  $about',
            style: TextStyle(color: palette.muted),
          ),
        ],
      ),
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15),
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamButtons(
          source: WatchedShareSource(session, share, canReact: false),
        ),
        IconButton(
          tooltip: 'Make $name large',
          onPressed: onLarge,
          icon: const Icon(Icons.zoom_out_map),
        ),
        IconButton(
          tooltip: 'Stop watching $name',
          onPressed: () => session.calls.watching.close(share),
          icon: const Icon(Icons.close),
        ),
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasLargeText(context)) ...[
            title,
            Align(alignment: Alignment.centerRight, child: buttons),
          ] else
            SizedBox(
              height: barHeight,
              child: Row(
                children: [
                  Expanded(child: title),
                  buttons,
                ],
              ),
            ),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: WithPointing(
              watching: session.calls.watching,
              share: share,
              child: _Frame(
                child: StreamPicture(
                  source: WatchedShareSource(session, share),
                  hasHeading: false,
                  child: _pressable(
                    WatchedPicture(session: session, share: share),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What stands in place of a picture has buttons of its own.
  Widget _pressable(Widget picture) => share.hasPicture
      ? GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The button above says it to a screen reader.
          excludeFromSemantics: true,
          onTap: onLarge,
          child: picture,
        )
      : picture;
}

/// Whether the small tiles leave a larger picture when they stand to its right than when
/// they stand below it, in [room].
bool standRight(Size room) {
  double widthIn(double width, double height) => min(width, height * 16 / 9);
  return widthIn(room.width - SmallTiles.width - _gap, room.height) >
      widthIn(room.width, room.height - SmallTiles.height);
}

/// The large picture in [child], with the other shares small beside it.
class WithSmallTiles extends StatelessWidget {
  const WithSmallTiles({
    super.key,
    required this.session,
    required this.shares,
    required this.onLarge,
    required this.child,
  });

  final Session session;

  /// The others.
  final List<WatchedShare> shares;
  final void Function(WatchedShare share) onLarge;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final isRight = standRight(box.biggest);
      return Flex(
        direction: isRight ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: child),
          if (shares.isNotEmpty)
            SmallTiles(
              session: session,
              shares: shares,
              onLarge: onLarge,
              direction: isRight ? Axis.vertical : Axis.horizontal,
            ),
        ],
      );
    },
  );
}

/// Leads from the one that is large to all of them.
class ShowAllButton extends StatelessWidget {
  const ShowAllButton({
    super.key,
    required this.onPressed,
    required this.isSmall,
  });

  final VoidCallback onPressed;

  /// Whether there is no room for the words.
  final bool isSmall;

  @override
  Widget build(BuildContext context) => isSmall
      ? IconButton(
          tooltip: 'Show all',
          onPressed: onPressed,
          icon: const Icon(Icons.grid_view),
        )
      : TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.grid_view, size: 18),
          label: const Text('Show all'),
        );
}

/// The other shares, small beside the one that is large.
class SmallTiles extends StatelessWidget {
  const SmallTiles({
    super.key,
    required this.session,
    required this.shares,
    required this.onLarge,
    required this.direction,
  });

  /// How wide they are in a column.
  static const width = 176.0;

  /// About how high they are in a row.
  static const height = 135.0;

  final Session session;
  final List<WatchedShare> shares;
  final void Function(WatchedShare share) onLarge;
  final Axis direction;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: direction,
    padding: direction == Axis.horizontal
        ? const EdgeInsets.fromLTRB(16, 0, 16, 8)
        : const EdgeInsets.only(right: 16),
    child: Flex(
      direction: direction,
      mainAxisSize: MainAxisSize.min,
      spacing: _gap,
      children: [
        for (final share in shares)
          SizedBox(
            key: ValueKey(share.id),
            width: width,
            child: _SmallTile(
              session: session,
              share: share,
              onLarge: () => onLarge(share),
            ),
          ),
      ],
    ),
  );
}

class _SmallTile extends StatelessWidget {
  const _SmallTile({
    required this.session,
    required this.share,
    required this.onLarge,
  });

  final Session session;
  final WatchedShare share;
  final VoidCallback onLarge;

  @override
  Widget build(BuildContext context) {
    final source = WatchedShareSource(session, share);
    final isElsewhere = StreamWindows.maybeOf(context)?.isOpen(source) ?? false;
    final words = isElsewhere
        ? 'In its own window'
        : share.phase == WatchPhase.asking
        ? 'Is this ${share.name}?'
        : source.end?.message ?? source.waiting;
    return Semantics(
      container: true,
      button: true,
      label: ['Make ${screenOf(share)} large', ?words].join('. '),
      onTap: onLarge,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: context.palette.corners,
        onTap: onLarge,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: _Frame(
                child: words == null
                    ? StreamView(source: source)
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            words,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 3,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
              ),
            ),
            Text(
              screenOf(share),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
