import 'dart:async';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import 'tone_choice.dart';
import 'tone_player.dart';
import 'tones.dart';
import 'wav_reader.dart';

Future<XFile?> _pickWav() => openFile(
  acceptedTypeGroups: const [
    XTypeGroup(
      label: 'WAV sounds, up to $maxSoundSeconds seconds',
      extensions: ['wav'],
    ),
  ],
);

/// Which sound each tone in [groups] makes, and how loud.
class ToneSettings extends StatefulWidget {
  const ToneSettings({
    super.key,
    required this.groups,
    required this.choices,
    required this.onChanged,
    required this.player,
    this.speakerId,
    this.pickFile = _pickWav,
    this.actions = const [],
    this.above,
  });

  static const microphone = [
    [Tone.mute, Tone.unmute],
    [Tone.deafen, Tone.undeafen],
    [Tone.stillThere],
  ];
  static const signs = [
    [Tone.hand],
    [Tone.knock],
  ];
  static const counters = [
    [Tone.counted, Tone.notCounted],
  ];
  static const timer = [
    [Tone.timeUp, Tone.breakOver],
  ];
  static const ready = [
    [Tone.readyCheck, Tone.everyoneReady],
  ];
  static const joining = [
    [Tone.join, Tone.arrive, Tone.depart],
  ];

  /// Those in a group should not sound alike.
  final List<List<Tone>> groups;

  /// Of all sounds, also those that are not in [groups].
  final Map<Tone, ToneChoice> choices;
  final ValueChanged<Map<Tone, ToneChoice>> onChanged;
  final TonePlayer player;
  final String? speakerId;
  final Future<XFile?> Function() pickFile;

  /// More buttons for all these sounds. With any, they are above the list.
  final List<Widget> actions;

  /// Between [actions] and the list.
  final Widget? above;

  @override
  State<ToneSettings> createState() => _ToneSettingsState();
}

class _ToneSettingsState extends State<ToneSettings> {
  final _problems = <Tone, String>{};

  static const _broken =
      "Your file can't be played, so you hear the original sound. "
      'Choose it again.';

  Iterable<Tone> get _tones => widget.groups.expand((group) => group);

  @override
  void initState() {
    super.initState();
    unawaited(_checkFiles());
  }

  ToneChoice _choice(Tone tone) => widget.choices[tone] ?? const ToneChoice();

  Future<void> _checkFiles() async {
    for (final tone in _tones) {
      final file = _choice(tone).file;
      if (file == null || await widget.player.own.read(file) != null) continue;
      if (!mounted) return;
      if (_choice(tone).file == file) setState(() => _problems[tone] = _broken);
    }
  }

  void _change(Tone tone, ToneChoice choice) =>
      widget.onChanged({...widget.choices, tone: choice});

  Future<void> _play(Tone tone, ToneChoice choice) async {
    final isChosen = await widget.player.play(
      tone,
      choice,
      speakerId: widget.speakerId,
    );
    if (mounted && !isChosen) setState(() => _problems[tone] = _broken);
  }

  void _choose(Tone tone, ToneChoice choice) {
    setState(() => _problems.remove(tone));
    _change(tone, choice);
    unawaited(_play(tone, choice));
  }

  Future<void> _chooseFile(Tone tone) async {
    try {
      final picked = await widget.pickFile();
      if (picked == null) return;
      final file = await widget.player.own.add(picked);
      if (mounted) _choose(tone, _choice(tone).withFile(file));
    } on SoundProblem catch (problem) {
      if (mounted) setState(() => _problems[tone] = problem.message);
    } on Exception {
      if (!mounted) return;
      setState(() => _problems[tone] = 'Null9 could not open a file window.');
    }
  }

  /// Changes these sounds, and leaves those of other settings as they are now.
  void _replace(Map<Tone, ToneChoice> choices) => widget.onChanged({
    for (final MapEntry(:key, :value) in widget.choices.entries)
      if (!_tones.contains(key)) key: value,
    ...choices,
  });

  void _reset() {
    final before = {for (final tone in _tones) tone: ?widget.choices[tone]};
    setState(_problems.clear);
    _replace(const {});
    ScaffoldMessenger.of(context)
      // An older "Undo" would take back something else.
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('The original sounds are back.'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _replace(before),
          ),
        ),
      );
  }

  /// Only files can be alike, because the built-in sounds all differ.
  bool _soundAlike(Tone a, Tone b) {
    final file = _choice(a).file;
    return file != null && file.id == _choice(b).file?.id;
  }

  @override
  Widget build(BuildContext context) {
    final reset = _tones.any((tone) => _choice(tone) != const ToneChoice())
        ? TextButton(
            onPressed: _reset,
            child: const Text('Use the original sounds'),
          )
        : null;
    final actions = widget.actions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [...actions, ?reset],
            ),
          ),
        ?widget.above,
        for (final group in widget.groups) ...[
          for (final tone in group) ...[
            _ToneRow(
              tone: tone,
              choice: _choice(tone),
              onStyle: (style) => _choose(tone, _choice(tone).withStyle(style)),
              onFile: () => unawaited(_chooseFile(tone)),
              onVolume: (volume) =>
                  _change(tone, _choice(tone).withVolume(volume)),
              onPlay: () => unawaited(_play(tone, _choice(tone))),
            ),
            if (_problems[tone] case final problem?) Problem(problem),
          ],
          for (final (i, first) in group.indexed)
            for (final second in group.skip(i + 1))
              if (_soundAlike(first, second))
                Note(
                  text:
                      '"${first.title}" and "${second.title}" sound the same, so you '
                      "can't tell them apart.",
                ),
        ],
        if (actions.isEmpty) ?reset,
      ],
    );
  }
}

class _ToneRow extends StatefulWidget {
  const _ToneRow({
    required this.tone,
    required this.choice,
    required this.onStyle,
    required this.onFile,
    required this.onVolume,
    required this.onPlay,
  });

  final Tone tone;
  final ToneChoice choice;
  final ValueChanged<ToneStyle> onStyle;
  final VoidCallback onFile;
  final ValueChanged<double> onVolume;
  final VoidCallback onPlay;

  @override
  State<_ToneRow> createState() => _ToneRowState();
}

class _ToneRowState extends State<_ToneRow> {
  /// Below this, the volume goes under the menu.
  static const _wide = 560.0;

  /// Keys move the slider without ever letting go of it, so wait for a pause.
  static const _pause = Duration(milliseconds: 400);

  Timer? _soon;
  var _isDragging = false;

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  void _onVolume(double volume) {
    widget.onVolume(volume);
    _soon?.cancel();
    if (!_isDragging) _soon = Timer(_pause, () => widget.onPlay());
  }

  void _onLetGo() {
    _isDragging = false;
    _soon?.cancel();
    _soon = Timer(Duration.zero, () => widget.onPlay());
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.tone.title;
    final choice = widget.choice;
    String inWords(double volume) =>
        volume == 0 ? 'Off' : '${(volume * 100).round()}%';
    double allowed(double volume) => max(volume, widget.tone.minVolume);
    final chosen = choice.file?.name ?? choice.style.title;
    final name = SizedBox(width: 108, child: Text(title));
    final menu = MenuAnchor(
      menuChildren: [
        for (final style in ToneStyle.values)
          MenuItemButton(
            onPressed: () => widget.onStyle(style),
            child: Text(style.title),
          ),
        MenuItemButton(
          onPressed: widget.onFile,
          child: const Text('Choose a file…'),
        ),
      ],
      builder: (context, menu, _) => Tooltip(
        message: chosen,
        excludeFromSemantics: true,
        child: OutlinedButton(
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  chosen,
                  semanticsLabel: 'Sound for $title, $chosen',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.arrow_drop_down),
            ],
          ),
        ),
      ),
    );
    final volume = [
      Expanded(
        child: Slider(
          value: choice.volume,
          // The same from 0 to 1 for all, so that equal volumes stand below each other.
          divisions: 20,
          semanticFormatterCallback: (value) =>
              'Volume for $title, ${inWords(allowed(value))}',
          onChangeStart: (_) => _isDragging = true,
          onChanged: (value) => _onVolume(allowed(value)),
          onChangeEnd: (_) => _onLetGo(),
        ),
      ),
      SizedBox(
        width: 48,
        child: ExcludeSemantics(
          child: Text(inWords(choice.volume), textAlign: TextAlign.end),
        ),
      ),
      IconButton(
        tooltip: 'Play $title',
        icon: const Icon(Icons.play_arrow),
        onPressed: choice.volume == 0 ? null : widget.onPlay,
      ),
    ];
    return LayoutBuilder(
      builder: (context, space) => space.maxWidth >= _wide
          ? Row(
              children: [
                name,
                SizedBox(width: 200, child: menu),
                ...volume,
              ],
            )
          : Padding(
              // Closer to its own slider than to the next sound.
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                spacing: 4,
                children: [
                  Row(
                    children: [
                      name,
                      Expanded(child: menu),
                    ],
                  ),
                  Row(children: volume),
                ],
              ),
            ),
    );
  }
}
