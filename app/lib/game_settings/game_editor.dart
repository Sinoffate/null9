import 'package:flutter/services.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/pressed_button.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import '../voice_input/game_voice.dart';
import '../voice_input/voice_settings.dart';
import 'game_choices.dart';
import 'game_switcher.dart';

/// Changes what differs during one game. Answers with the new choices, or null if the person
/// changed their mind.
class GameEditor extends StatefulWidget {
  const GameEditor({super.key, required this.games, required this.choices});

  final GameSwitcher games;
  final GameChoices choices;

  @override
  State<GameEditor> createState() => _GameEditorState();
}

class _GameEditorState extends State<GameEditor> {
  late VoiceMode? _mode = widget.choices.voice.mode;
  late HoldTrigger? _key = widget.choices.voice.talkKey;
  late double? _everyone = widget.choices.everyone;
  late double? _soundboards = widget.choices.soundboards;
  late double? _joinSounds = widget.choices.voice.joinSounds;

  /// Takes the keys while the person chooses one.
  final _keys = FocusNode(debugLabel: 'talk key of a game');
  final _button = FocusNode(debugLabel: 'change the talk key');
  bool _isChoosing = false;
  String? _problem;

  GameSwitcher get _games => widget.games;
  bool get _switchesKeys => _games.switchesKeys && _games.hotkeys != null;

  @override
  void dispose() {
    if (_isChoosing) _games.hotkeys!.endChoosing();
    _keys.dispose();
    _button.dispose();
    super.dispose();
  }

  void _choose() {
    // The desktop keeps a key from this window that a hotkey uses.
    _games.hotkeys!.beginChoosing((taken) {
      if (_games.hotkeys!.choices[taken]?.trigger case final key?) _take(key);
    });
    setState(() {
      _isChoosing = true;
      _problem = null;
    });
    _keys.requestFocus();
  }

  void _stopChoosing() {
    if (!_isChoosing) return;
    _games.hotkeys!.endChoosing();
    setState(() => _isChoosing = false);
  }

  void _take(HoldTrigger key) {
    if (!_isChoosing) return;
    _key = key;
    _stopChoosing();
    _button.requestFocus();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_isChoosing) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _stopChoosing();
        _button.requestFocus();
      } else if (HoldKey.fromUsb(event.physicalKey.usbHidUsage)
          case final key?) {
        _take(key);
      } else {
        setState(() => _problem = "That key can't be used. Try another one.");
      }
    }
    // Keep the key from also pressing a button or moving the focus.
    return KeyEventResult.handled;
  }

  void _onPointer(PointerDownEvent event) {
    if (holdButtonOf(event) case final button?) _take(button);
  }

  void _save() => Navigator.pop(
    context,
    GameChoices(
      widget.choices.game,
      voice: GameVoice(
        mode: _mode,
        talkKey: _mode == VoiceMode.voiceActivation ? null : _key,
        joinSounds: _joinSounds,
      ),
      everyone: _everyone,
      soundboards: _soundboards,
      people: widget.choices.people,
    ),
  );

  /// When the switch will mute the person, or null if it never does.
  String? _mutedWhen(VoiceMode normal) => switch ((normal, _mode ?? normal)) {
    (VoiceMode.pushToTalk, VoiceMode.voiceActivation) => 'starts',
    (VoiceMode.voiceActivation, VoiceMode.pushToTalk) => 'ends',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointer,
      child: AlertDialog(
        title: Text(widget.choices.game.name),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text('Talking', style: small),
                ListenableBuilder(
                  listenable: _games.voice,
                  builder: (context, _) => _talking(small),
                ),
                const Divider(),
                Text('Volumes', style: small),
                _Volume(
                  name: 'People',
                  volume: _everyone,
                  onChanged: (volume) => setState(() => _everyone = volume),
                ),
                _Volume(
                  name: 'Soundboards',
                  volume: _soundboards,
                  onChanged: (volume) => setState(() => _soundboards = volume),
                ),
                _Volume(
                  name: 'Join sounds',
                  volume: _joinSounds,
                  onChanged: (volume) => setState(() => _joinSounds = volume),
                ),
                const SizedBox(height: 4),
                Text(
                  '"As always" follows what you set on the other pages. These settings '
                  'stay on this computer.',
                  style: small,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }

  Widget _talking(TextStyle small) {
    final mutedWhen = _mutedWhen(_games.voice.normalMode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _Line(
          name: 'Open my microphone',
          child: Semantics(
            label: 'Open my microphone',
            child: SizedBox(
              width: MediaQuery.textScalerOf(context).scale(170),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<VoiceMode?>(
                  isExpanded: true,
                  value: _switchesKeys ? _mode : null,
                  onChanged: _switchesKeys
                      ? (mode) => setState(() => _mode = mode)
                      : null,
                  items: const [
                    DropdownMenuItem(child: Text('As always')),
                    DropdownMenuItem(
                      value: VoiceMode.voiceActivation,
                      child: Text('When I speak'),
                    ),
                    DropdownMenuItem(
                      value: VoiceMode.pushToTalk,
                      child: Text('While I hold a key'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!_switchesKeys)
          Text(
            'This desktop asks each time a key changes, so only volumes can switch by '
            'themselves.',
            style: small,
          )
        else ...[
          if (mutedWhen != null)
            Note(
              icon: Icons.mic_off_outlined,
              text:
                  'You will be muted when this game $mutedWhen, until you unmute '
                  'yourself. So your microphone never opens by surprise.',
            ),
          if (_mode != VoiceMode.voiceActivation) _talkKey(),
        ],
      ],
    );
  }

  Widget _talkKey() {
    final hotkey = _games.hotkeyOn(_key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _Line(
          name: 'Talk key',
          child: _isChoosing
              ? Focus(
                  focusNode: _keys,
                  onKeyEvent: _onKey,
                  onFocusChange: (hasFocus) {
                    if (!hasFocus) _stopChoosing();
                  },
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _problem ?? 'Press a key or mouse button. Esc cancels.',
                      style: TextStyle(color: context.palette.accent),
                    ),
                  ),
                )
              : Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(_key?.label ?? 'As always'),
                    if (_key != null)
                      IconButton(
                        tooltip: 'Talk key as always',
                        onPressed: () => setState(() => _key = null),
                        icon: const Icon(Icons.undo),
                      ),
                    OutlinedButton(
                      focusNode: _button,
                      onPressed: _choose,
                      child: const Text(
                        'Change',
                        semanticsLabel: 'Change the talk key',
                      ),
                    ),
                  ],
                ),
        ),
        if (hotkey != null && !_isChoosing)
          Note(
            title: hotkey == HotkeyAction.mute
                ? '${_key!.label} mutes you already.'
                : '${_key!.label} is the hotkey for "${hotkey.title}" already.',
            text: 'Choose another key. Until then, your usual talk key counts.',
          ),
      ],
    );
  }
}

/// Something with its name in front, or above where there is little room.
class _Line extends StatelessWidget {
  const _Line({required this.name, required this.child});

  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runAlignment: WrapAlignment.center,
      spacing: 8,
      children: [Text(name), child],
    ),
  );
}

/// A volume that is as always, or has a slider of its own.
class _Volume extends StatelessWidget {
  const _Volume({
    required this.name,
    required this.volume,
    required this.onChanged,
  });

  final String name;
  final double? volume;
  final ValueChanged<double?> onChanged;

  static String _inWords(double volume) =>
      volume == 0 ? 'Off' : '${(volume * 100).round()}%';

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        Expanded(child: Text(name)),
        if (volume case final volume?) ...[
          Expanded(
            child: Slider(
              value: volume,
              divisions: 20,
              semanticFormatterCallback: (value) => '$name, ${_inWords(value)}',
              onChanged: onChanged,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48),
            child: Text(_inWords(volume), textAlign: TextAlign.end),
          ),
          IconButton(
            tooltip: '$name as always',
            onPressed: () => onChanged(null),
            icon: const Icon(Icons.undo),
          ),
        ] else
          OutlinedButton(
            onPressed: () => onChanged(1),
            child: Text('As always', semanticsLabel: '$name, as always'),
          ),
      ],
    ),
  );
}
