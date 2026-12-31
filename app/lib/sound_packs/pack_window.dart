import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../sounds/join_sounds.dart' show louder;
import '../sounds/own_sounds.dart';
import '../sounds/sound_player.dart';
import '../sounds/tone_choice.dart';
import '../sounds/tone_settings.dart';
import '../sounds/tones.dart';
import '../theme/palette.dart';
import 'sound_pack.dart';
import 'sound_packs.dart';

/// Lets the person hear [pack] and use it. Nothing plays by itself. Answers whether they use
/// it now.
///
/// [from] is who shared it, and [source] is what the app knows it by.
Future<bool> showPack(
  BuildContext context,
  SoundPacks packs,
  SoundPack pack, {
  String? from,
  String? source,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          _PackWindow(packs: packs, pack: pack, from: from, source: source),
    ) ??
    false;

class _PackWindow extends StatefulWidget {
  const _PackWindow({
    required this.packs,
    required this.pack,
    required this.from,
    required this.source,
  });

  final SoundPacks packs;
  final SoundPack pack;
  final String? from;
  final String? source;

  @override
  State<_PackWindow> createState() => _PackWindowState();
}

class _PackWindowState extends State<_PackWindow> {
  /// What plays now, and which sound that is.
  SoundPlayback? _playback;
  Tone? _now;

  bool _isBusy = false;
  SoundPackException? _problem;

  SoundPack get _pack => widget.pack;

  @override
  void dispose() {
    _playback?.stop();
    super.dispose();
  }

  Int16List _samples(Tone tone) =>
      _pack.sounds[tone] ?? tone.samples(ToneStyle.original);

  void _stop() {
    _playback?.stop();
    setState(() => _playback = _now = null);
  }

  /// Plays [tones] one after the other, until something else plays.
  Future<void> _play(List<Tone> tones) async {
    _stop();
    final settings = widget.packs.voice.settings;
    for (final tone in tones) {
      final volume = settings.tones[tone]?.volume ?? 0;
      final playback = widget.packs.player!.start(
        // Someone who turned a sound off still wants to know what it would be.
        louder(_samples(tone), volume > 0 ? volume : const ToneChoice().volume),
        name: 'Call sounds',
        speakerId: widget.packs.voice.speakerForSounds,
      );
      setState(() {
        _playback = playback;
        _now = tone;
        _problem = null;
      });
      final isPlayed = await playback.done;
      if (!mounted || _playback != playback) return;
      if (!isPlayed) {
        setState(
          () => _problem = const SoundPackException(
            'Null9 could not play this sound. Check your speaker.',
          ),
        );
        break;
      }
    }
    _stop();
  }

  Future<void> _use() async {
    final messenger = ScaffoldMessenger.of(context);
    _stop();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.packs.use(
        messenger,
        _pack,
        from: widget.from,
        source: widget.source,
      );
      if (mounted) Navigator.pop(context, true);
    } on SoundPackException catch (problem) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = problem;
      });
    }
  }

  String get _about {
    const words = ['One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven'];
    final count = _pack.sounds.length;
    return [
      if (widget.from case final from?) 'From $from.',
      if (count == Tone.values.length)
        'All eight sounds are in it.'
      else
        '${words[count - 1]} ${count == 1 ? 'sound is' : 'sounds are'} in it. The '
            'original ones stay for the rest.',
    ].join(' ');
  }

  /// Those that nobody could tell apart.
  Iterable<(Tone, Tone)> get _alike sync* {
    final ids = {
      for (final tone in Tone.values)
        tone: _pack.ids[tone] ?? OwnSounds.idOf(_samples(tone)),
    };
    for (final group in [...ToneSettings.microphone, ...ToneSettings.joining]) {
      for (final (i, first) in group.indexed) {
        for (final second in group.skip(i + 1)) {
          if (ids[first] == ids[second]) yield (first, second);
        }
      }
    }
  }

  late final _notes = [
    for (final (first, second) in _alike)
      Note(
        title:
            '${first.title} and ${second.title} sound the same in this pack.',
        text: 'You could not tell them apart.',
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final isUsed = widget.packs.uses(_pack.ids);
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    return AlertDialog(
      title: Text(_pack.name),
      scrollable: true,
      content: SizedBox(
        width: 550,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(_about, style: muted),
            Column(
              spacing: 4,
              children: [
                if (isWide)
                  for (var i = 0; i < Tone.values.length; i += 2)
                    Row(
                      spacing: 16,
                      children: [
                        for (final tone in Tone.values.skip(i).take(2))
                          Expanded(child: _row(tone)),
                      ],
                    )
                else
                  for (final tone in Tone.values) _row(tone),
              ],
            ),
            if (_pack.quieted.isNotEmpty)
              Text(
                'Null9 made ${[for (final tone in Tone.values)
                  if (_pack.quieted.contains(tone)) '"${tone.title}"'].join(', ')} quieter.',
                style: muted,
              ),
            ..._notes,
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_play(Tone.values)),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play all'),
                ),
                Text(
                  'Listen to Mute and Unmute before you use it. Your volumes stay.',
                  style: muted,
                ),
              ],
            ),
            if (_problem case final problem?) Problem(problem.message),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(isUsed ? 'Close' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy || isUsed ? null : () => unawaited(_use()),
          child: Text(isUsed ? 'In use' : 'Use these sounds'),
        ),
      ],
    );
  }

  Widget _row(Tone tone) {
    final palette = context.palette;
    final isNow = tone == _now;
    final isIn = _pack.sounds.containsKey(tone);
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        color: isNow ? palette.selection : null,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(
              tone.title,
              style: TextStyle(
                color: isIn ? palette.text : palette.muted,
                fontWeight: isNow ? FontWeight.bold : null,
              ),
            ),
          ),
          if (isNow) Icon(Icons.graphic_eq, size: 18, color: palette.accent),
          if (!isIn)
            Text(
              'Original',
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
          IconButton(
            tooltip: isNow ? 'Stop ${tone.title}' : 'Play ${tone.title}',
            icon: Icon(isNow ? Icons.stop : Icons.play_arrow),
            onPressed: _isBusy
                ? null
                : isNow
                ? _stop
                : () => unawaited(_play([tone])),
          ),
        ],
      ),
    );
  }
}
