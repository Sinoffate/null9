import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkeys.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'board_sound.dart';
import 'soundboard.dart';

/// The sounds to play into the call, above whatever else is on screen.
class SoundboardCard extends StatelessWidget {
  const SoundboardCard({
    super.key,
    required this.board,
    required this.hotkeys,
    required this.channelName,
    required this.whyNot,
    required this.onPress,
    required this.onSettings,
    required this.onClose,
  });

  final Soundboard board;

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;
  final String channelName;

  /// Why this person can't play sounds now, or null when they can.
  final String? whyNot;
  final void Function(BoardSound sound) onPress;

  /// Opens the page to add and change sounds.
  final VoidCallback onSettings;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Soundboard',
        child: Material(
          color: palette.main,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: BorderSide(color: palette.muted),
          ),
          child: ListenableBuilder(
            listenable: Listenable.merge([board, hotkeys]),
            builder: (context, _) => SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Soundboard',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        autofocus: true,
                        tooltip: 'Close the soundboard',
                        onPressed: onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  if (whyNot case final reason?) Note(text: reason),
                  if (board.sounds.isEmpty)
                    const Text(
                      'You have no sounds yet. Add short sound files from this '
                      'device, and play them here.',
                      style: TextStyle(fontSize: 16),
                    )
                  else
                    _sounds(),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      if (board.sounds.isNotEmpty)
                        OutlinedButton(
                          onPressed: board.playing == null ? null : board.stop,
                          child: const Text('Stop the sound'),
                        ),
                      OutlinedButton(
                        onPressed: onSettings,
                        child: const Text('Add or change sounds'),
                      ),
                    ],
                  ),
                  if (whyNot == null)
                    Text(
                      'Everyone in $channelName hears these. Your microphone '
                      'stays as it is.',
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sounds() => LayoutBuilder(
    builder: (context, box) {
      const gap = 10.0;
      final width = ReadingScope.room(context) * 240;
      final columns = box.maxWidth >= 2 * width + gap ? 2 : 1;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final sound in board.sounds)
            SizedBox(
              width: (box.maxWidth - gap * (columns - 1)) / columns,
              child: _SoundButton(
                sound: sound,
                position: board.playing?.id == sound.id ? board.position : null,
                isHeld: board.playing?.id == sound.id && board.isHeld,
                hotkey: hotkeys?.choices[SoundHotkey(sound.id)]?.label,
                onPress: whyNot == null ? () => onPress(sound) : null,
              ),
            ),
        ],
      );
    },
  );
}

class _SoundButton extends StatelessWidget {
  const _SoundButton({
    required this.sound,
    required this.position,
    required this.isHeld,
    required this.hotkey,
    required this.onPress,
  });

  final BoardSound sound;

  /// How much of it has played, or null while it does not.
  final Duration? position;

  /// Whether it waits for the typed line that is read now.
  final bool isHeld;
  final String? hotkey;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final length = lengthInWords(sound.length);
    final position = this.position;
    final isPlaying = position != null;
    final colour = onPress == null
        ? palette.muted
        : isPlaying
        ? palette.warning
        : palette.text;
    return Semantics(
      button: true,
      enabled: onPress != null,
      // The seconds would be read out one after the other.
      label: [
        isPlaying ? 'Stop ${sound.name}' : 'Play ${sound.name}',
        isHeld ? 'comes after your line' : length,
        if (hotkey case final key?) 'key $key',
      ].join(', '),
      excludeSemantics: true,
      onTap: onPress,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          visualDensity: VisualDensity.standard,
          shape: RoundedRectangleBorder(borderRadius: palette.corners),
          side: BorderSide(
            color: isPlaying ? palette.warning : palette.line,
            width: 2,
          ),
        ),
        onPressed: onPress,
        child: Row(
          spacing: 12,
          children: [
            Icon(isPlaying ? Icons.stop : Icons.play_arrow, color: colour),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sound.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: onPress == null ? palette.muted : palette.text,
                    ),
                  ),
                  Text(
                    isHeld
                        ? 'Comes after your line'
                        : isPlaying
                        ? 'Playing, ${position.inSeconds} of $length'
                        : length,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.normal,
                      color: palette.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (hotkey case final key?)
              Text(
                key,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.normal,
                  color: palette.muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
