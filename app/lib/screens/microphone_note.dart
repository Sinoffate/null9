import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../help/help_view.dart';
import '../theme/palette.dart';
import 'call_bar.dart' show attemptCall;

/// Says that nobody can hear this person, and what they can do about it.
class MicrophoneNote extends StatelessWidget {
  const MicrophoneNote({
    super.key,
    required this.calls,
    required this.problem,
    required this.isDeafened,
  });

  final CallService calls;
  final MicrophoneProblem problem;
  final bool isDeafened;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (title, help, button) = switch (problem) {
      MicrophoneProblem.refused => (
        'Null9 cannot use your microphone',
        'Allow the microphone to talk.',
        'Allow microphone',
      ),
      MicrophoneProblem.blocked => (
        'Null9 cannot use your microphone',
        switch (Theme.of(context).platform) {
          TargetPlatform.android =>
            'Allow the microphone in your phone settings, under Permissions.',
          _ =>
            'Allow the microphone in the Windows settings. "Let desktop apps access '
                'your microphone" must be on too.',
        },
        'Open settings',
      ),
      MicrophoneProblem.missing => (
        'No microphone is connected',
        'Connect one, and then unmute.',
        null,
      ),
    };
    final listening = isDeafened
        ? 'Nobody can hear you.'
        : 'You can hear everyone, but they cannot hear you.';
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.warning),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: palette.text,
              ),
            ),
            Text(
              '$listening $help',
              style: TextStyle(fontSize: 16, height: 1.5, color: palette.text),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (button != null)
                  Flexible(
                    child: SizedBox(
                      // The full width of a phone.
                      width: 400,
                      child: FilledButton(
                        onPressed: () =>
                            attemptCall(context, calls.fixMicrophone),
                        child: Text(button, textAlign: TextAlign.center),
                      ),
                    ),
                  ),
                HelpSign(switch (Theme.of(context).platform) {
                  _ when problem == MicrophoneProblem.missing =>
                    'Nobody hears me',
                  TargetPlatform.android => 'Android blocks my microphone',
                  TargetPlatform.windows => 'Windows blocks my microphone',
                  _ => 'Nobody hears me',
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
