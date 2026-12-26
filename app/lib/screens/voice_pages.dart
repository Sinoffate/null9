import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../sounds/sound_player.dart';
import '../voice_input/sound_settings.dart';
import '../voice_input/talk_key_settings.dart';
import '../voice_input/voice_input.dart';

/// Gives the settings pages below it the microphone choices.
class VoiceScope extends InheritedNotifier<VoiceInput> {
  const VoiceScope({super.key, required VoiceInput voice, required super.child})
    : super(notifier: voice);

  static VoiceInput of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VoiceScope>()!.notifier!;
}

const _padding = EdgeInsets.fromLTRB(28, 12, 28, 28);

class SoundPage extends StatefulWidget {
  const SoundPage({super.key});

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  CallService? _calls;

  /// Kept, because every new one would start listening again.
  Stream<double>? _level;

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
    final isInCall = _calls!.state.value.phase != CallPhase.idle;
    if (isInCall == (_level != null)) return;
    setState(() => _level = isInCall ? _calls!.microphoneLevel : null);
  }

  @override
  Widget build(BuildContext context) {
    final voice = VoiceScope.of(context);
    return SingleChildScrollView(
      padding: _padding,
      child: SoundSettings(
        settings: voice.settings,
        onChanged: voice.change,
        microphones: voice.calls.microphones,
        speakers: voice.calls.speakers,
        test: voice.test,
        callLevel: _level,
        hasSounds: SoundPlayer.forThisSystem() != null,
        canHoldKey: voice.watcher != null,
      ),
    );
  }
}

class ShortcutsPage extends StatelessWidget {
  const ShortcutsPage({super.key, this.system});

  /// Null for the one the app runs on.
  final KeySystem? system;

  @override
  Widget build(BuildContext context) {
    final voice = VoiceScope.of(context);
    return SingleChildScrollView(
      padding: _padding,
      child: TalkKeySettings(
        chosen: voice.settings.talkKey,
        onChosen: (key) => voice.change(voice.settings.withTalkKey(key)),
        system: system ?? KeySystem.current,
        lastResult: voice.keyResult,
      ),
    );
  }
}
