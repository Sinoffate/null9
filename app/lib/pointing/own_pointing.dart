import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../theme/palette.dart';
import 'pointing_notice.dart';

/// Stands above [child] in the panel of what this person shares while someone may point at it.
class OwnPointing extends StatefulWidget {
  const OwnPointing({
    super.key,
    required this.watching,
    required this.hasPreview,
    required this.child,
  });

  final Watching watching;

  /// Whether this person can see the dot in a preview, where it can't be on their screen.
  final bool hasPreview;
  final Widget child;

  @override
  State<OwnPointing> createState() => _OwnPointingState();
}

class _OwnPointingState extends State<OwnPointing> {
  /// Whose first dot a screen reader has spoken of.
  ShareDevice? _spoken;

  void _speak(String text) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      TextDirection.ltr,
    ),
  );

  /// Once for each who points, and not for each place.
  void _tell(ShareDevice? pointer, {required bool hasDot}) {
    if (_spoken != null && _spoken!.identity != pointer?.identity) {
      _spoken = null;
      _speak('Pointing ended');
    }
    if (_spoken == null && pointer != null && hasDot) {
      _spoken = pointer;
      _speak('${pointer.name} points on your screen');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_line(), widget.child],
  );

  static const _gap = EdgeInsets.only(bottom: 8);

  Widget _line() => ValueListenableBuilder(
    valueListenable: widget.watching.state,
    builder: (context, state, _) => ValueListenableBuilder(
      valueListenable: widget.watching.ownDot,
      builder: (context, dot, _) {
        final own = state.own;
        final pointer = own?.pointer;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _tell(pointer, hasDot: dot != null);
        });
        final palette = context.palette;
        final words = TextStyle(fontSize: 14, color: palette.listText);
        void end() => widget.watching.letPoint(null);
        if (pointer != null) {
          return Padding(
            padding: _gap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Icon(pointingIcon, size: 18, color: palette.listText),
                    Expanded(
                      child: Text(
                        '${pointer.name} ${dot == null ? 'may point' : 'points'}',
                        style: words,
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.listText,
                        side: BorderSide(color: palette.listMuted),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(48, 44),
                      ),
                      onPressed: end,
                      child: const Text(
                        'End it',
                        semanticsLabel: 'End the pointing',
                      ),
                    ),
                  ],
                ),
                if (!own!.isDotOnScreen && !widget.hasPreview)
                  Text(
                    'Only the viewers see the dot here.',
                    style: TextStyle(fontSize: 14, color: palette.listMuted),
                  ),
              ],
            ),
          );
        }
        if (own?.lostPointer case final lost?) {
          return Padding(
            padding: _gap,
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.info_outline, size: 18, color: palette.listText),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      "${lost.name} stopped watching and can't point now",
                      style: words,
                    ),
                  ),
                ),
                IconButton(
                  color: palette.listText,
                  tooltip: 'Close',
                  onPressed: end,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          );
        }
        return const SizedBox.shrink();
      },
    ),
  );
}

/// Beside a viewer of this person's share: lets them point, or ends it.
class LetPointButton extends StatelessWidget {
  const LetPointButton({
    super.key,
    required this.watching,
    required this.own,
    required this.viewer,
    required this.name,
  });

  final Watching watching;
  final OwnShareState own;
  final ShareDevice viewer;
  final String name;

  @override
  Widget build(BuildContext context) {
    if (own.pointer?.identity == viewer.identity) {
      return FilledButton(
        onPressed: () => watching.letPoint(null),
        child: Text('End it', semanticsLabel: 'End the pointing of $name'),
      );
    }
    final canPoint = own.canPoint.contains(viewer.identity);
    return OutlinedButton.icon(
      onPressed: canPoint ? () => watching.letPoint(viewer) : null,
      icon: const Icon(pointingIcon, size: 18),
      label: Text(
        'Let them point',
        semanticsLabel: canPoint
            ? 'Let $name point'
            : 'Let $name point. Needs a newer Null9 to point',
      ),
    );
  }
}
