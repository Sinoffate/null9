import 'package:material_ui/material_ui.dart';

import '../call/night_voice.dart';
import '../theme/palette.dart';
import 'parts.dart';

/// Turns night voice on and off, beside the choice of microphone.
class NightVoiceSwitch extends StatelessWidget {
  const NightVoiceSwitch({super.key, required this.night});

  final NightVoice night;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: night.state,
    builder: (context, state, _) {
      final palette = context.palette;
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              title: const Text('Night voice'),
              subtitle: const Text(
                'Talk softly, and others hear you louder. Until you leave this '
                'call.',
              ),
              value: state.isOn,
              onChanged: (isOn) => isOn ? night.turnOn() : night.turnOff(),
            ),
            if (_about(state) case (final icon, final words)?)
              Semantics(
                liveRegion: true,
                container: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(icon, size: 18, color: palette.text),
                      Expanded(
                        child: Text(
                          words,
                          style: TextStyle(fontSize: 14, color: palette.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  static (IconData, String)? _about(NightVoiceState state) => switch (state) {
    NightVoiceState.off || NightVoiceState.on => null,
    NightVoiceState.loudRoom => (
      Icons.info_outline,
      'Your room is not quiet. Others hear more of it too.',
    ),
    NightVoiceState.failed => (
      Icons.warning_amber,
      'Night voice did not start. Others hear you as before.',
    ),
    NightVoiceState.stopped => (
      Icons.warning_amber,
      'Night voice stopped. Others hear you as before.',
    ),
  };
}

/// Says in the panel of the call that night voice is on, or did not start.
class NightVoiceLine extends StatelessWidget {
  const NightVoiceLine({super.key, required this.night});

  /// Null while there is nothing to say.
  static NightVoiceLine? of(NightVoice night) =>
      night.state.value == NightVoiceState.off
      ? null
      : NightVoiceLine(night: night);

  final NightVoice night;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, words, colour, button, label, onTap) = night.isOn
        ? (
            Icons.bedtime_outlined,
            'Night voice is on',
            palette.listText,
            'Turn off',
            'Turn off night voice',
            night.turnOff,
          )
        : (
            Icons.warning_amber,
            night.state.value == NightVoiceState.stopped
                ? 'Night voice stopped'
                : 'Night voice did not start',
            palette.listDanger,
            'Try again',
            'Try night voice again',
            night.turnOn,
          );
    final isLarge = hasLargeText(context);
    final change = TextButton(
      style: TextButton.styleFrom(
        foregroundColor: colour,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(48, 32),
      ),
      onPressed: onTap,
      child: Text(
        button,
        semanticsLabel: label,
        style: const TextStyle(
          fontSize: 14,
          decoration: TextDecoration.underline,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 6,
          children: [
            Icon(icon, size: 16, color: colour),
            Expanded(
              child: Text(words, style: TextStyle(fontSize: 14, color: colour)),
            ),
            if (!isLarge) change,
          ],
        ),
        // Beside it, large words would get one to a line.
        if (isLarge) change,
      ],
    );
  }
}
