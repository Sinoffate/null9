import 'package:material_ui/material_ui.dart';

import '../call/cameras.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// Says that this person's camera is on.
class SeenSign extends StatelessWidget {
  const SeenSign({super.key, required this.session, this.fontSize = 14});

  final Session session;
  final double fontSize;

  /// Whether the camera is on, but does not get through to anyone.
  bool get _hasProblem => session.camerasOfCall.any(
    (camera) => camera.isMine && camera.sign == CameraSign.problem,
  );

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.listTalking;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.videocam_outlined, size: fontSize + 2, color: colour),
        Flexible(
          child: Text(
            _hasProblem ? 'Your camera is on' : 'Others see you',
            style: TextStyle(
              fontSize: fontSize,
              color: colour,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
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
