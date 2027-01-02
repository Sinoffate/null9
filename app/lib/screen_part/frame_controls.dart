import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'part_page.dart';
import 'share_frame.dart';

/// Says in the panel of what this person shares that it is only a part of their screen, and
/// lets them move the frame.
class FrameControls extends StatelessWidget {
  const FrameControls._(this._frame);

  /// Null while they share all of a screen, a window or nothing.
  static FrameControls? of(Session session) =>
      session.shareFrame.framing.isInPart
      ? FrameControls._(session.shareFrame)
      : null;

  final ShareFrame _frame;

  void _move(BuildContext context) => unawaited(
    _frame.move(
      (shared) =>
          choosePart(context, shared.look, start: shared.part, isSharing: true),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (_frame.isMoving || _frame.framing == Framing.lost) {
      final (title, words) = _frame.isMoving
          ? (
              'You are moving the frame',
              _frame.isCardOurs
                  ? 'Viewers see the pause card. Your picture goes on when you '
                        'have chosen.'
                  : 'Viewers see the pause card.',
            )
          : (
              'Your screen has changed',
              'Viewers see the pause card. Look at the frame before they see '
                  'your screen again.',
            );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Semantics(
            container: true,
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: palette.listText,
                  ),
                ),
                Text(
                  words,
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
              ],
            ),
          ),
          if (!_frame.isMoving)
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: palette.selection,
                foregroundColor: palette.listText,
                minimumSize: const Size(48, 44),
              ),
              onPressed: () => _move(context),
              icon: const Icon(Icons.crop, size: 18),
              label: const Text('Look at it'),
            ),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'You share a part of your screen',
          style: TextStyle(fontSize: 14, color: palette.listText),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: palette.listText,
            minimumSize: const Size(48, 44),
          ),
          onPressed: () => _move(context),
          child: const Text('Move the frame'),
        ),
      ],
    );
  }
}
