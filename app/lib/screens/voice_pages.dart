import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../timer/timer_sign.dart';
import '../call/call_service.dart';
import '../files/file_settings.dart';
import '../screenshots/screenshots.dart';
import '../game_settings/game_switcher.dart';
import '../call_check/check_window.dart';
import '../cameras/camera_settings.dart';
import '../control/programs.dart';
import '../headset/headset_buttons.dart';
import '../headset/headset_settings.dart';
import '../rounds/ready_card.dart';
import '../counters/counter_hotkeys.dart';
import '../hotkeys/hotkey_settings.dart';
import '../hotkeys/hotkeys.dart';
import '../sound_packs/app_sounds.dart';
import '../sound_packs/sound_packs.dart';
import '../soundboard/soundboard_page.dart';
import '../soundboard/soundboard_scope.dart';
import '../sounds/tone_player.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../voice_input/sound_settings.dart';
import '../phone_call/making_way.dart';
import '../phone_call/making_way_settings.dart';
import '../voice_input/voice_input.dart';
import '../whispers/whisper_parts.dart';
import 'parts.dart';
import 'call_places.dart';
import 'priority_parts.dart';

/// Gives the settings pages below it the microphone choices and the hotkeys.
class VoiceScope extends InheritedNotifier<VoiceInput> {
  const VoiceScope({
    super.key,
    required VoiceInput voice,
    this.hotkeys,
    this.gameSwitcher,
    this.onSeeGames,
    this.headset,
    this.makingWay,
    this.onHotkeys,
    required super.child,
  }) : super(notifier: voice);

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;

  /// Null where the app can't ask for the buttons of headsets.
  final HeadsetButtons? headset;

  /// Null on a computer.
  final MakingWay? makingWay;

  /// Opens the page of the hotkeys.
  final VoidCallback? onHotkeys;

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

  static MakingWay? makingWayOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.makingWay;

  static (HeadsetButtons, VoidCallback?)? headsetOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<VoiceScope>()!;
    return switch (scope.headset) {
      null => null,
      final headset => (headset, scope.onHotkeys),
    };
  }
}

class SoundPage extends StatefulWidget {
  const SoundPage({super.key, required this.settings, this.session});

  final Settings settings;

  /// The server that a check for bad sound goes to.
  final Session? session;

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  CallService? _calls;

  /// Kept, because every new one would start listening again.
  Stream<double>? _level;
  bool _isForMusic = false;
  bool _hasNightVoice = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final calls = VoiceScope.of(context).calls;
    if (calls == _calls) return;
    _forget();
    _calls = calls
      ..state.addListener(_onCall)
      ..nightVoice.state.addListener(_onCall);
    _onCall();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    _calls?.state.removeListener(_onCall);
    _calls?.nightVoice.state.removeListener(_onCall);
  }

  void _onCall() {
    final state = _calls!.state.value;
    final isInCall = state.phase != CallPhase.idle;
    final hasNightVoice = _calls!.nightVoice.isOn;
    if (isInCall == (_level != null) &&
        state.isForMusic == _isForMusic &&
        hasNightVoice == _hasNightVoice) {
      return;
    }
    setState(() {
      _isForMusic = state.isForMusic;
      _hasNightVoice = hasNightVoice;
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
          ListenableBuilder(
            listenable: widget.settings,
            builder: (context, _) => SoundSettings(
              settings: voice.settings,
              onChanged: voice.change,
              microphones: voice.calls.microphones,
              speakers: voice.calls.speakers,
              canSplitSpeakers:
                  widget.settings.triesLater && voice.calls.canSplitSpeakers,
              test: voice.test,
              callLevel: _level,
              isForMusic: _isForMusic,
              hasNightVoice: _hasNightVoice,
              check: switch (widget.session) {
                final session? when CallPlaces.maybeOf(context) != null => (
                  session.server?.name ?? 'the server',
                  () => showSoundCheck(context, session),
                ),
                _ => null,
              },
              sounds: TonePlayer.forThisSystem(),
              appSounds: switch (SoundPackScope.of(context)) {
                final packs? when packs.player != null => AppSounds(packs),
                _ => null,
              },
              usesButton: voice.usesButton,
              hasSigns: widget.settings.triesLater,
              countsByKey:
                  widget.settings.triesLater &&
                  VoiceScope.hotkeysOf(context) != null,
              timerSound: widget.settings.triesLater
                  ? playsTimerSound(widget.settings)
                  : null,
              onTimerSound: (isOn) =>
                  setTimerSound(widget.settings, isOn: isOn),
              readySound: widget.settings.triesLater
                  ? playsReadySound(widget.settings)
                  : null,
              onReadySound: (isOn) =>
                  setReadySound(widget.settings, isOn: isOn),
            ),
          ),
          if (VoiceScope.makingWayOf(context) case final way?)
            MakingWaySettings(way: way),
          if (VoiceScope.headsetOf(context) case (
            final headset,
            final onHotkeys,
          ))
            HeadsetSettings(buttons: headset, onHotkeys: onHotkeys),
          if (widget.settings.triesNext)
            CameraSettings(
              cameras: voice.calls.cameras,
              settings: widget.settings,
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
  const HotkeysPage({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: context.palette.page(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        HotkeySettings(
          hotkeys: VoiceScope.hotkeysOf(context)!,
          counters: settings.triesLater
              ? counterKeys(context, VoiceScope.hotkeysOf(context)!)
              : const [],
          system: KeySystem.current,
          hasCameras: settings.triesNext,
          hasTerminal: settings.triesLater,
          hasSigns: settings.triesLater,
          sounds: hotkeysOn(SoundboardScope.of(context)),
          whispers: WhisperScope.of(context)?.keys ?? const [],
          showsLater: settings.triesLater,
          aboutScreenshots: switch (FileSettings.of(context)) {
            // Under Wayland the desktop's own window has the say.
            final settings? when KeySystem.current != KeySystem.wayland =>
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Leave Null9's own windows out"),
                subtitle: const Text(
                  'Your screenshots show what is behind them. Pictures of the screen that '
                  'other programs take in that moment do too.',
                ),
                value: leavesOwnWindowsOut(settings),
                onChanged: (leavesOut) =>
                    setLeavesOwnWindowsOut(settings, leavesOut),
              ),
            _ => null,
          },
        ),
        if (ProgramsScope.pageOf(context) case final open?)
          TextButton(
            onPressed: open,
            child: const Text('Let a button box or a script press buttons'),
          ),
      ],
    ),
  );
}
