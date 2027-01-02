import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/encryption_status.dart';
import '../theme/palette.dart';
import 'call_places.dart';
import 'parts.dart';

/// Says in the call panel that others may hear this person badly, and leads to the settings.
class TroubleNote extends StatelessWidget {
  const TroubleNote({super.key, required this.calls, required this.trouble});

  /// Null while there is nothing to say, or something about the encryption comes first.
  static TroubleNote? of(CallService calls) {
    final state = calls.state.value;
    final isWaiting =
        state.phase != CallPhase.inCall ||
        EncryptionStatus.of(state).step == EncryptionStep.failing;
    return switch (state.microphoneTrouble) {
      final trouble? when !isWaiting => TroubleNote(
        calls: calls,
        trouble: trouble,
      ),
      _ => null,
    };
  }

  final CallService calls;
  final MicrophoneTrouble trouble;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (title, why) = switch (trouble) {
      MicrophoneTrouble.tooQuiet => (
        'You are hard to hear',
        'Your microphone is very quiet.',
      ),
      MicrophoneTrouble.distorted => (
        'Your voice is distorted',
        'Your microphone is set too loud.',
      ),
    };
    // Side by side they fit only like this.
    const padding = EdgeInsets.symmetric(horizontal: 8);
    final close = OutlinedButton(
      style: OutlinedButton.styleFrom(padding: padding),
      onPressed: calls.closeMicrophoneTrouble,
      child: const Text('Close'),
    );
    // A guest has no settings here.
    final hasSettings = !CallPlaces.of(context).session.isGuest;
    final look = FilledButton(
      style: FilledButton.styleFrom(padding: padding),
      onPressed: () {
        calls.closeMicrophoneTrouble();
        CallPlaces.of(context).openSound();
      },
      child: const Text('Look at it'),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: Container(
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
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: palette.text,
              ),
            ),
            Text(why, style: TextStyle(fontSize: 14, color: palette.muted)),
            const SizedBox(height: 8),
            if (hasLargeText(context))
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [if (hasSettings) look, close],
              )
            else
              Row(
                spacing: 8,
                children: [
                  Expanded(child: close),
                  if (hasSettings) Expanded(child: look),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
