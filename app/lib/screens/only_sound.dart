import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'share_volume.dart';
import 'watching_view.dart' show screenOf;

/// What a share says in place of its picture while the person closed that.
String onlySoundStatus(WatchedShare share) => switch (share.phase) {
  WatchPhase.reconnecting => 'Reconnecting',
  _ when share.hasSound => 'Only the sound',
  _ => 'No sound right now',
};

/// Closes the picture of a share. Its sound goes on.
class OnlySoundButton extends StatelessWidget {
  const OnlySoundButton({
    super.key,
    required this.session,
    required this.share,
  });

  final Session session;
  final WatchedShare share;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Only the sound',
    onPressed: () => session.calls.watching.closePicture(share),
    icon: const Icon(Icons.hide_image_outlined),
  );
}

/// What stays of a share while its picture is closed.
class OnlySoundLine extends StatelessWidget {
  const OnlySoundLine({super.key, required this.session, required this.share});

  final Session session;
  final WatchedShare share;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final watching = session.calls.watching;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        decoration: BoxDecoration(
          color: palette.code,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        // The buttons go below the name where there is no room beside it.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                const Icon(Icons.hide_image_outlined, size: 20),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        screenOf(share),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          onlySoundStatus(share),
                          style: TextStyle(fontSize: 14, color: palette.muted),
                        ),
                      ),
                    ],
                  ),
                ),
                ShareVolumeButton(session: session, share: share),
              ],
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: () => watching.openPicture(share),
                  icon: const Icon(Icons.image_outlined, size: 20),
                  label: Text(
                    'Show the picture',
                    semanticsLabel: 'Show the picture of ${screenOf(share)}',
                  ),
                ),
                OutlinedButton(
                  onPressed: () => watching.close(share),
                  child: Text(
                    'Stop',
                    semanticsLabel: 'Stop watching ${screenOf(share)}',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
