import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../game_settings/game_switcher.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../soundboard/soundboard_page.dart';
import '../soundboard/soundboard_scope.dart';
import '../sounds/tone_player.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../voice_input/sound_settings.dart';
import '../voice_input/voice_input.dart';
import '../whispers/whisper_parts.dart';
import 'parts.dart';
import 'priority_parts.dart';

/// Gives the settings pages below it the microphone choices and the hotkeys.
class VoiceScope extends InheritedNotifier<VoiceInput> {
  const VoiceScope({
    super.key,
    required VoiceInput voice,
    this.hotkeys,
    this.gameSwitcher,
    this.onSeeGames,
    required super.child,
  }) : super(notifier: voice);

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;

  /// Null on a phone, and until the person sees what comes after 0.5.0.
  final GameSwitcher? gameSwitcher;

  /// Opens the page with the settings for each game.
  final VoidCallback? onSeeGames;

  static GameSwitcher? gameSwitcherOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.gameSwitcher;

  static VoiceInput of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.notifier!;

  static Hotkeys? hotkeysOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.hotkeys;
}

class SoundPage extends StatefulWidget {
  const SoundPage({super.key, required this.settings});

  final Settings settings;

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  CallService? _calls;

  /// Kept, because every new one would start listening again.
  Stream<double>? _level;
  bool _isForMusic = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final calls = VoiceScope.of(context).calls;
    if (calls == _calls) return;
    _calls?.state.removeListener(_onCall);
    _calls = calls..state.addListener(_onCall);
    _onCall();
  }

  @override
  void dispose() {
    _calls?.state.removeListener(_onCall);
    super.dispose();
  }

  void _onCall() {
    final state = _calls!.state.value;
    final isInCall = state.phase != CallPhase.idle;
    if (isInCall == (_level != null) && state.isForMusic == _isForMusic) return;
    setState(() {
      _isForMusic = state.isForMusic;
      _level = isInCall ? _level ?? _calls!.microphoneLevel : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final voice = VoiceScope.of(context);
    return SingleChildScrollView(
      padding: context.palette.page(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 28,
        children: [
          if (VoiceScope.gameSwitcherOf(context) case final games?)
            _GameNote(games: games),
          SoundSettings(
            settings: voice.settings,
            onChanged: voice.change,
            microphones: voice.calls.microphones,
            speakers: voice.calls.speakers,
            test: voice.test,
            callLevel: _level,
            isForMusic: _isForMusic,
            sounds: TonePlayer.forThisSystem(),
            usesButton: voice.usesButton,
          ),
          PrioritySettings(settings: widget.settings),
          SoundboardHearing(settings: widget.settings),
        ],
      ),
    );
  }
}

/// Says that a game has settings of its own, while it runs.
class _GameNote extends StatelessWidget {
  const _GameNote({required this.games});

  final GameSwitcher games;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: games,
    builder: (context, _) => switch (games.playing) {
      null => const SizedBox.shrink(),
      final game => Note(
        icon: Icons.sports_esports_outlined,
        text:
            '${game.name} runs with settings of its own. What you change here counts '
            'now, and after the game too.',
        action: TextButton(
          onPressed: context
              .dependOnInheritedWidgetOfExactType<VoiceScope>()!
              .onSeeGames,
          child: const Text('See them'),
        ),
      ),
    },
  );
}

class HotkeysPage extends StatelessWidget {
  const HotkeysPage({super.key});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: context.palette.page(top: 12),
    child: HotkeySettings(
      hotkeys: VoiceScope.hotkeysOf(context)!,
      system: KeySystem.current,
      sounds: hotkeysOn(SoundboardScope.of(context)),
      whispers: WhisperScope.of(context)?.keys ?? const [],
    ),
  );
}
