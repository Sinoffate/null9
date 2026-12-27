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
class SoundPicker extends StatefulWidget {
  const SoundPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.isPicked = false,
  });

  final VoiceSound value;
  final ValueChanged<VoiceSound> onChanged;

  /// Whether a person chose the bitrate already. Until then it follows the codec.
  final bool isPicked;

  @override
  State<SoundPicker> createState() => _SoundPickerState();
}

class _SoundPickerState extends State<SoundPicker> {
  static const _normal = 96;
  static const _normalForMusic = 128;
  static const _slow = 192;

  late bool _isPicked = widget.isPicked;

  void _pickMode(SoundMode mode) => widget.onChanged(
    VoiceSound(
      mode: mode,
      kbps: _isPicked
          ? widget.value.kbps
          : mode == SoundMode.music
          ? _normalForMusic
          : _normal,
    ),
  );

  void _pickBitrate(int kbps) {
    _isPicked = true;
    widget.onChanged(VoiceSound(mode: widget.value.mode, kbps: kbps));
  }

  @override
  Widget build(BuildContext context) {
    final sound = widget.value;
    // Another app may have set one that is not on the list.
    final bitrates = {32, 64, _normal, _normalForMusic, _slow, 256, sound.kbps};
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
          onChanged: (mode) => _pickMode(mode!),
        ),
        Muted(
          sound.isForMusic
              ? 'Keeps instruments and background sound. Noise removal is off, '
                    'so use headphones.'
              : 'Clear speech. Noise removal works as each person set it.',
        ),
        DropdownButtonFormField<int>(
          // It keeps its own choice, and the codec can change this one.
          key: ValueKey(sound.kbps),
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
          onChanged: (kbps) => _pickBitrate(kbps!),
        ),
        Muted(
          'Each person who talks sends about ${sound.kbpsSent} kbps. Everyone '
          'else in the call receives that much for each of them.'
          '${sound.isForMusic ? ' With music, that goes on for as long as their microphone is open, also in pauses.' : ''}'
          '${sound.kbps >= _slow ? ' It may break up on slow connections.' : ''}',
        ),
      ],
    );
  }
}
