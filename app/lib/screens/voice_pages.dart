import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call_check/check_window.dart';
import '../cameras/camera_settings.dart';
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
import '../voice_input/voice_input.dart';
import '../whispers/whisper_parts.dart';
import 'call_places.dart';
import 'priority_parts.dart';

/// Gives the settings pages below it the microphone choices and the hotkeys.
class VoiceScope extends InheritedNotifier<VoiceInput> {
  const VoiceScope({
    super.key,
    required VoiceInput voice,
    this.hotkeys,
    required super.child,
  }) : super(notifier: voice);

  /// Null where the app can't watch keys.
  final Hotkeys? hotkeys;

  static VoiceInput of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.notifier!;

  static Hotkeys? hotkeysOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.hotkeys;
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
          SoundSettings(
            settings: voice.settings,
            onChanged: voice.change,
            microphones: voice.calls.microphones,
            speakers: voice.calls.speakers,
            canSplitSpeakers:
                widget.settings.triesLater && voice.calls.canSplitSpeakers,
            test: voice.test,
            callLevel: _level,
            isForMusic: _isForMusic,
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
          ),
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

class HotkeysPage extends StatelessWidget {
  const HotkeysPage({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: context.palette.page(top: 12),
    child: HotkeySettings(
      hotkeys: VoiceScope.hotkeysOf(context)!,
      system: KeySystem.current,
      hasCameras: settings.triesNext,
      sounds: hotkeysOn(SoundboardScope.of(context)),
      whispers: WhisperScope.of(context)?.keys ?? const [],
      showsLater: settings.triesLater,
    ),
  );
}
