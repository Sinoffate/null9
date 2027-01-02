import 'dart:async';

import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../screens/parts.dart';
import '../state/call_volumes.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'board_sound.dart';
import 'soundboard.dart';
import 'soundboard_scope.dart';

/// The page of the settings to add, change and try out sounds.
class SoundboardPage extends StatefulWidget {
  const SoundboardPage({super.key});

  @override
  State<SoundboardPage> createState() => _SoundboardPageState();
}

class _SoundboardPageState extends State<SoundboardPage> {
  String? _problem;
  bool _isAdding = false;
  Soundboard? _board;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _board = SoundboardScope.of(context);
  }

  @override
  void dispose() {
    // Nobody would find the button to stop it.
    if (_board?.trying != null) {
      final board = _board!;
      scheduleMicrotask(() => unawaited(board.stop()));
    }
    super.dispose();
  }

  Future<void> _add() async {
    setState(() {
      _isAdding = true;
      _problem = null;
    });
    final problem = await _board!.add();
    if (!mounted) return;
    setState(() {
      _isAdding = false;
      _problem = problem;
    });
  }

  Future<void> _try(BoardSound sound) async {
    setState(() => _problem = null);
    try {
      await _board!.tryOut(sound);
    } on CallException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final board = _board;
    if (board == null) return const SizedBox.shrink();
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 956),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Text(
                  'Your sounds stay on this device. Others hear them only when '
                  'you play one.',
                  style: muted,
                ),
                FilledButton(
                  onPressed: _isAdding ? null : _add,
                  child: Text(_isAdding ? 'Adding…' : 'Add a sound'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final sound in board.sounds)
              _SoundRow(
                key: ValueKey(sound.id),
                board: board,
                sound: sound,
                hotkeys: SoundboardScope.hotkeysOf(context),
                onTry: () => _try(sound),
              ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Note(text: problem),
              ),
            const SizedBox(height: 16),
            Text(
              'WAV, OGG Vorbis and MP3 files of up to 15 seconds work. Loud '
              'sounds are turned down to about the loudness of a voice. You '
              'need permission to speak in a channel to play sounds there.',
              style: muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _SoundRow extends StatelessWidget {
  const _SoundRow({
    super.key,
    required this.board,
    required this.sound,
    required this.hotkeys,
    required this.onTry,
  });

  final Soundboard board;
  final BoardSound sound;
  final Hotkeys? hotkeys;
  final VoidCallback onTry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTrying = board.trying?.id == sound.id;
    final percent = '${(sound.volume * 100).round()}%';
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          sound.name,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        Text(
          '${sound.fileName}, ${lengthInWords(sound.length)}',
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      ],
    );
    final controls = [
      SizedBox(
        width: 160,
        child: Slider(
          value: sound.volume,
          divisions: 20,
          label: percent,
          semanticFormatterCallback: (value) =>
              '${sound.name}, volume ${(value * 100).round()} percent',
          onChanged: (volume) => board.setVolume(sound, volume),
        ),
      ),
      if (hotkeys case final hotkeys?)
        ListenableBuilder(
          listenable: hotkeys,
          builder: (_, _) => Text(
            hotkeys.choices[SoundHotkey(sound.id)]?.label ?? 'No key',
            style: TextStyle(color: palette.muted),
          ),
        ),
      OutlinedButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) =>
              _EditSound(board: board, sound: sound, hotkeys: hotkeys),
        ),
        child: Text('Edit', semanticsLabel: 'Edit ${sound.name}'),
      ),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final play = IconButton.outlined(
            tooltip: isTrying
                ? 'Stop ${sound.name}'
                : 'Play ${sound.name} to yourself',
            onPressed: onTry,
            icon: Icon(isTrying ? Icons.stop : Icons.play_arrow),
          );
          final isWide = box.maxWidth >= 600 * ReadingScope.room(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: 16,
                children: [
                  play,
                  Expanded(child: about),
                  if (isWide) ...controls,
                ],
              ),
              if (!isWide)
                Wrap(
                  spacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: controls,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _EditSound extends StatefulWidget {
  const _EditSound({
    required this.board,
    required this.sound,
    required this.hotkeys,
  });

  final Soundboard board;
  final BoardSound sound;
  final Hotkeys? hotkeys;

  @override
  State<_EditSound> createState() => _EditSoundState();
}

class _EditSoundState extends State<_EditSound> {
  late final _name = TextEditingController(text: widget.sound.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty && name != widget.sound.name) {
      widget.board.rename(widget.sound, name);
    }
    Navigator.pop(context);
  }

  Future<void> _remove() async {
    Navigator.pop(context);
    final hotkeys = widget.hotkeys;
    final use = SoundHotkey(widget.sound.id);
    if (hotkeys != null && hotkeys.choices[use] != null) {
      unawaited(hotkeys.change(hotkeys.choices.having(use, null)));
    }
    await widget.board.remove(widget.sound);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Edit ${widget.sound.name}'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          TextField(
            controller: _name,
            maxLength: Soundboard.longestName,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (_) => _done(),
          ),
          if (widget.hotkeys case final hotkeys?)
            HotkeySettings(
              hotkeys: hotkeys,
              system: KeySystem.current,
              sounds: hotkeysOn(widget.board),
              only: [SoundHotkey(widget.sound.id, title: widget.sound.name)],
            ),
          TextButton.icon(
            onPressed: _remove,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove this sound'),
          ),
        ],
      ),
    ),
    actions: [FilledButton(onPressed: _done, child: const Text('Done'))],
  );
}

/// How this person hears the sounds of others.
class SoundboardHearing extends StatelessWidget {
  const SoundboardHearing({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final volume = settings.soundboardVolume;
      final now = volume == 0 ? 'Off' : '${(volume * 100).round()}%';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text('Soundboards: $now', style: text.titleSmall),
          Slider(
            value: volume,
            divisions: 20,
            label: now,
            semanticFormatterCallback: (value) => value == 0
                ? 'Soundboards off'
                : 'Soundboards at ${(value * 100).round()} percent',
            onChanged: (volume) => settings.soundboardVolume = volume,
          ),
          Text(
            'Sounds that other people play into the call.',
            style: text.bodySmall,
          ),
          Text(
            "Null9 knows a soundboard only by what the other person's app says. "
            'A changed app could play sounds as if they were its voice. You can '
            'always turn one person down.',
            style: text.bodySmall?.copyWith(color: context.palette.muted),
          ),
        ],
      );
    },
  );
}
