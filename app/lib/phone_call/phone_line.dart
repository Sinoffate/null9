import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/cameras.dart';
import '../screens/call_bar.dart';
import '../screens/panel_question.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';

/// Says in the call panel what a phone call took from this call, one thing at a time: first
/// the microphone, then a shared screen, then the camera. Null if there is nothing to say.
Widget? phoneLine(CallService calls, CallActions actions) {
  final state = calls.state.value;
  final phone = state.phone;
  if (phone.isBusy) {
    return const _Line(
      icon: Icons.phone_outlined,
      text:
          'Your phone is in use. You hear nothing here, and nobody hears you.',
    );
  }
  // Then the panel says who muted them.
  if (actions.maySpeak) {
    switch (phone.microphone) {
      case PhoneMicrophone.closed:
        return _Line(
          icon: Icons.phone_outlined,
          text: 'You are muted since your phone rang',
          button: 'Unmute',
          onPressed: actions.mute,
        );
      case PhoneMicrophone.openAgain:
        return _Line(
          icon: Icons.phone_outlined,
          text: 'Others hear you again',
          button: 'Mute',
          onPressed: actions.mute,
        );
      case PhoneMicrophone.asItWas:
    }
  }
  if (phone.isShareHeld) {
    return PanelQuestion(
      title: 'Your screen is covered',
      text:
          'Your phone rang while you shared your screen. Viewers see "Paused" '
          'and no picture.',
      buttons: [
        OutlinedButton(
          style: PanelQuestion.tight,
          onPressed: actions.stopSharing,
          child: const Text('Stop'),
        ),
        FilledButton(
          style: PanelQuestion.tight,
          onPressed: calls.goOnSharing,
          child: const Text('Go on'),
        ),
      ],
    );
  }
  final camera = actions.camera;
  if (calls.cameras.ended == CameraEnd.phoneRang && camera != null) {
    return _Line(
      icon: Icons.videocam_off_outlined,
      text: 'Your camera is off since your phone rang',
      button: 'Turn on',
      label: 'Turn on your camera',
      onPressed: camera,
    );
  }
  return null;
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.text,
    this.button,
    this.label,
    this.onPressed,
  });

  final IconData icon;
  final String text;
  final String? button;

  /// What a screen reader says for [button], where that is too short.
  final String? label;
  final Future<void> Function()? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isLarge = hasLargeText(context);
    final action = switch (button) {
      null => null,
      final button => TextButton(
        style: TextButton.styleFrom(
          foregroundColor: palette.listText,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(48, 48),
        ),
        onPressed: switch (onPressed) {
          null => null,
          final press => () => unawaited(press()),
        },
        child: Text(
          button,
          semanticsLabel: label,
          style: const TextStyle(
            fontSize: 14,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: 8,
          children: [
            Icon(icon, size: 18, color: palette.listText),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  text,
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
              ),
            ),
            if (!isLarge) ?action,
          ],
        ),
        // Beside it, large words would get one to a line.
        if (isLarge) ?action,
      ],
    );
  }
}
