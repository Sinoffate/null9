import 'package:material_ui/material_ui.dart';

import '../call/voice_sound.dart';
import '../permissions/parts.dart' show Muted;

String _nameOf(SoundMode mode) => switch (mode) {
  SoundMode.voice => 'Opus for voice',
  SoundMode.music => 'Opus for music',
};

/// Such as `Opus for voice, 96 kbps`.
String soundInWords(VoiceSound sound) =>
    '${_nameOf(sound.mode)}, ${sound.kbps} kbps';

/// Chooses the codec and bitrate of a voice channel.
class SoundPicker extends StatelessWidget {
  const SoundPicker({super.key, required this.value, required this.onChanged});

  final VoiceSound value;
  final ValueChanged<VoiceSound> onChanged;

  static const _normal = 96;
  static const _slow = 192;

  @override
  Widget build(BuildContext context) {
    final sound = value;
    // Another app may have set one that is not on the list.
    final bitrates = {32, 64, _normal, 128, _slow, 256, sound.kbps};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        DropdownButtonFormField<SoundMode>(
          initialValue: sound.mode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Codec'),
          items: [
            for (final mode in SoundMode.values)
              DropdownMenuItem(value: mode, child: Text(_nameOf(mode))),
          ],
          onChanged: (mode) =>
              onChanged(VoiceSound(mode: mode!, kbps: sound.kbps)),
        ),
        Muted(
          sound.isForMusic
              ? 'Keeps instruments and background sound. Noise removal is off, '
                    'so others also hear the room you are in.'
              : 'Clear speech. Noise removal works as each person set it.',
        ),
        const SizedBox(height: 4),
        DropdownButtonFormField<int>(
          initialValue: sound.kbps,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Bitrate'),
          items: [
            for (final kbps in bitrates.toList()..sort())
              DropdownMenuItem(
                value: kbps,
                child: Text('$kbps kbps${kbps == _normal ? ' (normal)' : ''}'),
              ),
          ],
          onChanged: (kbps) =>
              onChanged(VoiceSound(mode: sound.mode, kbps: kbps!)),
        ),
        Muted(
          'Everyone who talks sends about ${sound.kbpsSent} kbps, and everyone '
          'else receives that from each of them.'
          '${sound.isForMusic ? ' With music, that goes on for as long as their microphone is open, also in pauses.' : ''}'
          '${sound.kbps > _normal ? ' In our tests, this sounded no better than $_normal kbps.' : ''}'
          '${sound.kbps >= _slow ? ' It may break up on slow connections.' : ''}',
        ),
      ],
    );
  }
}
