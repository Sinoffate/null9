import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/installed_games.dart';
import '../activity/pick_program.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import '../voice_input/voice_settings.dart';
import 'game_choices.dart';
import 'game_editor.dart';
import 'game_picker.dart';
import 'game_switcher.dart';

/// The games with settings of their own, and the switch for all of them.
class GameSettingsSection extends StatefulWidget {
  const GameSettingsSection({super.key, required this.games, this.pickProgram});

  final GameSwitcher games;
  final PickProgram? pickProgram;

  @override
  State<GameSettingsSection> createState() => _GameSettingsSectionState();
}

class _GameSettingsSectionState extends State<GameSettingsSection> {
  /// What was not on this computer at the last look. Nothing is deleted for that.
  Set<Game> _gone = const {};

  GameSwitcher get _games => widget.games;

  @override
  void initState() {
    super.initState();
    unawaited(_lookForGone());
  }

  Future<void> _lookForGone() async {
    final gone = <Game>{};
    if (!_games.isOn) return;
    for (final GameChoices(:game) in _games.games) {
      if (!await _games.isThere(game.program ?? game.folder!)) gone.add(game);
    }
    if (mounted) setState(() => _gone = gone);
  }

  void _turn(bool isOn) {
    _games.isOn = isOn;
    unawaited(_lookForGone());
  }

  Future<void> _add() async {
    final game = await showDialog<Game>(
      context: context,
      builder: (_) =>
          GamePicker(games: _games, pickProgram: widget.pickProgram),
    );
    if (game == null || !mounted) return;
    await _change(
      _games.games.where((one) => one.game == game).firstOrNull ??
          GameChoices(game),
    );
  }

  Future<void> _change(GameChoices choices) async {
    final changed = await showDialog<GameChoices>(
      context: context,
      // A click beside it would lose what was changed.
      barrierDismissible: false,
      builder: (_) => GameEditor(games: _games, choices: choices),
    );
    if (changed != null) _games.keep(changed);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_games, _games.settings, _games.hotkeys]),
    builder: (context, _) {
      final all = [..._games.games]
        ..sort(
          (a, b) =>
              a.game.name.toLowerCase().compareTo(b.game.name.toLowerCase()),
        );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('Settings for each game'),
          const SizedBox(height: 4),
          Text(
            'They count while the game runs. Your own settings come back when it ends.',
            style: TextStyle(fontSize: 16, color: context.palette.muted),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Switch my settings when a game starts'),
            subtitle: const Text(
              'Null9 looks only for the games in this list. It tells nobody, not even '
              'your server.',
            ),
            value: _games.isOn,
            onChanged: _turn,
          ),
          if (_games.isOn) ...[
            const SizedBox(height: 8),
            if (all.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'No game has settings yet',
                  style: TextStyle(fontSize: 16, color: context.palette.muted),
                ),
              ),
            for (final choices in all) ...[
              const Divider(height: 1),
              _GameRow(
                games: _games,
                choices: choices,
                isGone: _gone.contains(choices.game),
                onChange: () => _change(choices),
              ),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                onPressed: _add,
                icon: const Icon(Icons.add),
                label: const Text('Add a game'),
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.games,
    required this.choices,
    required this.isGone,
    required this.onChange,
  });

  final GameSwitcher games;
  final GameChoices choices;
  final bool isGone;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final game = choices.game;
    final playing = games.playing;
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final key = games.switchesKeys ? choices.voice.talkKey : null;
    final hotkey = games.hotkeyOn(key);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: LayoutBuilder(
        builder: (context, size) {
          // Leaves room for the name in a narrow window.
          final isNarrow = size.maxWidth < 520;
          return Row(
            spacing: isNarrow ? 4 : 12,
            children: [
              Avatar(id: game.name, name: game.name),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      game.name,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      isGone
                          ? 'Not found on this computer'
                          : games.isRunning(game) &&
                                playing != null &&
                                playing != game
                          ? 'Runs too, but ${playing.name} started later'
                          : summaryOf(choices),
                      style: muted,
                    ),
                    if (hotkey != null)
                      Text(
                        '${key!.label} is the hotkey for "${hotkey.title}", so your usual '
                        'talk key counts',
                        style: TextStyle(
                          fontSize: 14,
                          color: context.palette.warning,
                        ),
                      ),
                  ],
                ),
              ),
              if (playing == game)
                if (isNarrow)
                  const Tooltip(
                    message: 'Runs now',
                    child: Icon(Icons.sports_esports_outlined, size: 18),
                  )
                else
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(Icons.sports_esports_outlined, size: 18),
                      Text('Runs now'),
                    ],
                  ),
              if (isNarrow)
                IconButton(
                  tooltip: 'Change the settings for ${game.name}',
                  onPressed: onChange,
                  icon: const Icon(Icons.edit_outlined),
                )
              else
                OutlinedButton.icon(
                  onPressed: onChange,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(
                    'Change',
                    semanticsLabel: 'Change the settings for ${game.name}',
                  ),
                ),
              IconButton(
                tooltip: 'Remove the settings for ${game.name}',
                onPressed: () => games.remove(game),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// What differs during the game, in a few words.
String summaryOf(GameChoices choices) {
  final GameChoices(:voice, :everyone, :soundboards, :people) = choices;
  String level(String of, double volume) =>
      volume == 0 ? '$of off' : '$of ${(volume * 100).round()}%';
  final volumes = [
    if (everyone != null) level('people', everyone),
    if (people.isNotEmpty) 'single people',
    if (soundboards != null) level('soundboards', soundboards),
    if (voice.joinSounds case final volume?) level('join sounds', volume),
  ].join(', ');
  final parts = [
    if (voice.mode == VoiceMode.voiceActivation)
      'Opens when I speak'
    else if (voice.talkKey case final key?)
      'Talk key ${key.label}'
    else if (voice.mode == VoiceMode.pushToTalk)
      'Opens while I hold a key',
    if (volumes.isNotEmpty) volumes[0].toUpperCase() + volumes.substring(1),
  ];
  return parts.isEmpty ? 'Everything as always' : parts.join('. ');
}
