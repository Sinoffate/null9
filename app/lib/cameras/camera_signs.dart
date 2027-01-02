import 'package:camera_background/camera_background.dart';
import 'package:material_ui/material_ui.dart';

import '../call/cameras.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'camera_choices.dart';
import 'camera_preview.dart' show nameOfBehind;

/// Says that this person's camera is on, and when nobody sees it all the same.
class SeenSign extends StatelessWidget {
  const SeenSign({super.key, required this.session, this.fontSize = 14});

  final Session session;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final sign = session.camerasOfCall
        .where((camera) => camera.isMine)
        .firstOrNull
        ?.sign;
    final isHeldBack = sign == CameraSign.heldBack;
    final palette = context.palette;
    final colour = isHeldBack ? palette.listText : palette.listAccent;
    return Semantics(
      // Nobody may believe that others see them, or that they don't.
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Icon(
            isHeldBack ? Icons.videocam_off_outlined : Icons.videocam_outlined,
            size: fontSize + 2,
            color: colour,
          ),
          Flexible(
            child: Text(
              switch (sign) {
                // It is on, but does not get through to anyone.
                CameraSign.problem => 'Your camera is on',
                CameraSign.heldBack => 'Nobody sees you right now',
                _ => 'Others see you',
              },
              style: TextStyle(
                fontSize: fontSize,
                color: colour,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Why nobody sees this person while their camera is on, and what they can do. Leave it out
/// unless it [hasNews], because an empty one still takes the gap between two lines.
class BackgroundNote extends StatelessWidget {
  const BackgroundNote({
    super.key,
    required this.session,
    required this.settings,
    required this.onChange,
  });

  final Session session;
  final Settings settings;

  /// Shows the person their own picture, where they can choose something else.
  final VoidCallback? onChange;

  bool get hasNews =>
      session.isCameraOn &&
      switch (session.calls.cameras.background) {
        BackgroundState.runs || BackgroundState.starting => false,
        BackgroundState.tooSlow || BackgroundState.stopped => true,
      };

  @override
  Widget build(BuildContext context) {
    if (!hasNews) return const SizedBox.shrink();
    final cameras = session.calls.cameras;
    final name = nameOfBehind(settings.behindMe);
    final hasStopped = cameras.background == BackgroundState.stopped;
    final (title, text) = hasStopped
        ? ('The $name has stopped', 'Nobody sees you until it works again.')
        : ("The $name can't keep up", 'Your picture comes back with it.');
    final palette = context.palette;
    const change = Text('Change it', textAlign: TextAlign.center);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.main,
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: palette.text,
              ),
            ),
            Text(text, style: TextStyle(fontSize: 14, color: palette.muted)),
            const SizedBox(height: 8),
            if (hasStopped)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(onPressed: onChange, child: change),
                  FilledButton(
                    onPressed: cameras.tryBackgroundAgain,
                    child: const Text('Try again'),
                  ),
                ],
              )
            else
              FilledButton(onPressed: onChange, child: change),
          ],
        ),
      ),
    );
  }
}

/// The same on a phone, with the way to end it.
class SeenLine extends StatelessWidget {
  const SeenLine({super.key, required this.session, required this.onStop});

  final Session session;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.selection,
        borderRadius: palette.corners,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            SeenSign(session: session, fontSize: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
                minimumSize: const Size(48, 48),
              ),
              onPressed: onStop,
              icon: const Icon(Icons.videocam_off_outlined, size: 20),
              label: const Text('Stop camera'),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Mako's camera", or "your camera".
String cameraOf(Session session, CallCamera camera) => camera.isMine
    ? 'your camera'
    : "${session.nameOf(camera.personId.split(':').first)}'s camera";

/// Names every camera of the call that did not pass the check, for the call panel.
class CameraProblems extends StatelessWidget {
  const CameraProblems({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.listDanger;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final camera in session.camerasOfCall)
          if (camera.sign == CameraSign.problem)
            Semantics(
              liveRegion: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 16, color: colour),
                  Flexible(
                    child: Text(
                      'Problem with ${cameraOf(session, camera)}',
                      style: TextStyle(fontSize: 14, color: colour),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// Says why this person's camera went off without them, until they read it.
class CameraNote extends StatefulWidget {
  const CameraNote({super.key, required this.session, required this.onAgain});

  final Session session;

  /// Shows the person their own picture again.
  final VoidCallback onAgain;

  @override
  State<CameraNote> createState() => _CameraNoteState();
}

class _CameraNoteState extends State<CameraNote> {
  /// What the person has read.
  CameraEnd? _read;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final ended = session.callCameraLimits == null
        ? null
        : switch (session.calls.cameras.ended) {
            // The call panel says that.
            CameraEnd.phoneRang => null,
            final ended => ended,
          };
    if (ended == null) _read = null;
    // Another message says who stopped it.
    final isStopped = session.callChannel?.isCameraStoppedHere ?? false;
    if (ended == null || ended == _read || isStopped) {
      return const SizedBox.shrink();
    }
    final refusal = session.cameraRefusal;
    return Padding(
      padding: context.palette.notice,
      child: Note(
        icon: Icons.videocam_off_outlined,
        title: 'Your camera is off.',
        text: switch (ended) {
          CameraEnd.notAllowed when refusal == null =>
            'This call has no more room for cameras.',
          _ => '${ended.message} The call goes on.',
        },
        action: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (refusal == null)
              OutlinedButton(
                onPressed: widget.onAgain,
                child: const Text('Turn on again'),
              ),
            IconButton(
              tooltip: 'Close',
              onPressed: () => setState(() => _read = ended),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
