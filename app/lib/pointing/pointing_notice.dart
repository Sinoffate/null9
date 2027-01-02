import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../screens/parts.dart' show hasLargeText;
import '../theme/palette.dart';

/// A dot in a ring, for everything about pointing.
const pointingIcon = Icons.radio_button_checked;

/// The picture of a share in [child], and above it what this person can do with pointing.
class WithPointing extends StatefulWidget {
  const WithPointing({
    super.key,
    required this.watching,
    required this.share,
    required this.child,
  });

  final Watching watching;

  /// Null while there is none.
  final WatchedShare? share;
  final Widget child;

  @override
  State<WithPointing> createState() => _WithPointingState();
}

class _WithPointingState extends State<WithPointing> {
  /// A lower place has no room for anything above the picture.
  static const _least = 280.0;

  /// The picture would start again if it came into another place of the tree.
  final _picture = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final WithPointing(:watching, :share) = widget;
    final child = KeyedSubtree(key: _picture, child: widget.child);
    if (share == null || share.turn == PointingTurn.none) return child;
    return LayoutBuilder(
      builder: (context, box) {
        final notice = PointingNotice(watching: watching, share: share);
        if (box.maxHeight >= _least && !hasLargeText(context)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              notice,
              Expanded(child: child),
            ],
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            Align(
              alignment: Alignment.bottomCenter,
              // Words about the end go away by themselves. The rest stays, so it has to be small.
              child:
                  share.turn != PointingTurn.ended &&
                      share.turn != PointingTurn.passedOn
                  ? Align(
                      alignment: Alignment.bottomRight,
                      child: Material(
                        color: context.palette.panel,
                        child: PointingControls(
                          watching: watching,
                          share: share,
                        ),
                      ),
                    )
                  : SingleChildScrollView(child: notice),
            ),
          ],
        );
      },
    );
  }
}

/// Says that this person may point, that they do, or that it is over.
class PointingNotice extends StatelessWidget {
  const PointingNotice({
    super.key,
    required this.watching,
    required this.share,
  });

  final Watching watching;
  final WatchedShare share;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = share.name;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    void stop() => watching.stopPointing(share);
    final (title, text) = switch (share.turn) {
      PointingTurn.none => ('', ''),
      PointingTurn.offered => (
        '$name lets you point',
        'Your ${isTouch ? 'finger' : 'mouse'} shows as a dot with your name, '
            'once you start.',
      ),
      PointingTurn.on => (
        "You point on $name's screen",
        isTouch
            ? 'The dot is a little above your finger.'
            : 'Everyone who watches sees your dot. A click makes a larger '
                  'ring, and presses nothing.',
      ),
      PointingTurn.resting => ('You can point again when $name goes on', ''),
      PointingTurn.ended => ('$name ended the pointing', ''),
      PointingTurn.passedOn => (
        '$name lets ${share.pointer?.name ?? 'someone else'} point now',
        '',
      ),
    };
    final buttons = switch (share.turn) {
      PointingTurn.offered => [
        OutlinedButton(
          onPressed: stop,
          child: Text(
            isTouch ? 'No' : 'No, thanks',
            semanticsLabel: 'No, thanks',
          ),
        ),
        FilledButton(
          onPressed: () => watching.startPointing(share),
          child: const Text('Start pointing'),
        ),
      ],
      PointingTurn.on => [
        OutlinedButton(onPressed: stop, child: const Text('Stop pointing')),
      ],
      _ => const <Widget>[],
    };
    final isOver =
        share.turn == PointingTurn.ended || share.turn == PointingTurn.passedOn;
    final words = Row(
      spacing: 12,
      children: [
        Icon(
          share.turn == PointingTurn.resting ? Icons.pause : pointingIcon,
          size: 20,
          color: share.turn == PointingTurn.offered
              ? palette.warning
              : palette.muted,
        ),
        Expanded(
          child: Semantics(
            container: true,
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (text.isNotEmpty)
                  Text(
                    text,
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
              ],
            ),
          ),
        ),
        if (isOver)
          IconButton(
            tooltip: 'Close',
            onPressed: stop,
            icon: const Icon(Icons.close),
          ),
      ],
    );
    return Material(
      color: palette.panel,
      borderRadius: palette.corners,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth >= 560 && !hasLargeText(context)
              ? Row(
                  spacing: 8,
                  children: [
                    Expanded(child: words),
                    ...buttons,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    words,
                    if (buttons.isNotEmpty)
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: buttons,
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The same as a small sign, among the controls of a picture that fills a window or screen.
class PointingControls extends StatelessWidget {
  const PointingControls({
    super.key,
    required this.watching,
    required this.share,
    this.hasOthersBeside = false,
  });

  final Watching watching;
  final WatchedShare share;

  /// Other buttons stand in the same row, so a narrow one has room for no words.
  final bool hasOthersBeside;

  static const _wide = 700.0;

  @override
  Widget build(BuildContext context) {
    final (text, button, onPressed) = switch (share.turn) {
      PointingTurn.offered => (
        '${share.name} lets you point',
        'Start pointing',
        () => watching.startPointing(share),
      ),
      PointingTurn.on => (
        'You point',
        'Stop',
        () => watching.stopPointing(share),
      ),
      PointingTurn.resting => ('Pointing waits', null, null),
      _ => (null, null, null),
    };
    if (text == null) return const SizedBox.shrink();
    if (hasOthersBeside &&
        (MediaQuery.sizeOf(context).width < _wide || hasLargeText(context))) {
      return IconButton(
        tooltip: switch (button) {
          'Stop' => 'Stop pointing',
          final button? => '$text. $button',
          null => text,
        },
        onPressed: onPressed,
        disabledColor: Colors.white54,
        icon: Icon(
          share.turn == PointingTurn.on
              ? Icons.stop_circle_outlined
              : pointingIcon,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.end,
        spacing: 8,
        children: [
          const Icon(pointingIcon, size: 18),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: hasOthersBeside ? 220 : double.infinity,
            ),
            child: Text(text, overflow: TextOverflow.ellipsis),
          ),
          if (button != null)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: DefaultTextStyle.of(context).style.color,
              ),
              onPressed: onPressed,
              child: Text(
                button,
                semanticsLabel: button == 'Stop' ? 'Stop pointing' : null,
              ),
            ),
        ],
      ),
    );
  }
}
