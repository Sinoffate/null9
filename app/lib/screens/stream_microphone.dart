import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../call/viewer_voice.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../voice_input/voice_settings.dart';
import 'call_bar.dart' show attemptCall;

/// The switch that lets those who only watch hear the person too. It says whether they do
/// right now.
class StreamMicrophone extends StatelessWidget {
  const StreamMicrophone({
    super.key,
    required this.session,
    this.isInPanel = true,
  });

  final Session session;

  /// Whether it stands among the channels, which have colours of their own.
  final bool isInPanel;

  String _status(ViewerVoiceState state, {required bool mayTurnOn}) {
    final calls = session.calls;
    if (!state.isOn) {
      if (state.notice case final notice?) return notice;
      if (!mayTurnOn) return 'Not during the call of another channel.';
      return session.callChannel == null
          ? 'Off.'
          : 'Off. People in voice still hear you.';
    }
    if (session.callChannel != null && calls.state.value.isMuted) {
      return 'You are muted, so they don\'t hear you.';
    }
    if (calls.watching.state.value.own?.viewers.isEmpty ?? true) {
      return 'Nobody watches yet.';
    }
    if (!state.isReady) return 'Connecting.';
    if (state.isOpen) return 'They hear you now.';
    final voice = session.voice;
    final settings = voice.settings;
    if (settings.mode == VoiceMode.voiceActivation) {
      return 'It opens when you speak.';
    }
    if (voice.usesButton) {
      return session.callChannel == null
          ? 'Join voice to get the button to talk.'
          : 'Hold the button to talk.';
    }
    final key = settings.talkKey;
    if (key == null) return 'Choose a key to talk in the settings.';
    return switch (voice.keyResult) {
      null => 'Getting your talk key ready.',
      Watching(:final chosenByDesktop) =>
        'Hold ${chosenByDesktop ?? key.label} to talk.',
      _ => 'Your talk key does not work. See the settings.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final voice = session.calls.viewerVoice;
    return ListenableBuilder(
      listenable: Listenable.merge([
        voice.state,
        session.voice,
        session.calls.state,
        session.calls.watching.state,
      ]),
      builder: (context, _) {
        final palette = context.palette;
        final state = voice.state.value;
        final mayTurnOn = voice.canTurnOn;
        final (front, muted, accent) = isInPanel
            ? (palette.listText, palette.listMuted, palette.listTalking)
            : (palette.text, palette.muted, palette.talkingFill);
        final status = _status(state, mayTurnOn: mayTurnOn);
        return Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                horizontalTitleGap: 8,
                minLeadingWidth: 0,
                secondary: Icon(
                  state.isOn ? Icons.mic : Icons.mic_off_outlined,
                  size: 18,
                  color: state.isOpen ? accent : front,
                ),
                title: Text(
                  'Viewers hear your mic',
                  style: TextStyle(fontSize: 14, color: front),
                ),
                value: state.isOn,
                onChanged: !state.isOn && !mayTurnOn
                    ? null
                    : (on) => on
                          ? attemptCall(context, voice.turnOn)
                          : voice.turnOff(),
              ),
              Semantics(
                // Otherwise it would be read out at every word.
                liveRegion: state.notice != null,
                child: Text(
                  [
                    status,
                    if (state.isOn && session.callChannel != null)
                      'Without headphones, they may hear the others too.',
                  ].join(' '),
                  style: TextStyle(
                    fontSize: 14,
                    color: state.isOpen
                        ? accent
                        : state.notice != null
                        ? front
                        : muted,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Tells the others in a call that a microphone among them also goes to people who only
/// watch, because it can pick up more than one voice.
class HeardByViewers extends StatelessWidget {
  const HeardByViewers({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final names = {
      for (final id in session.calls.state.value.heardByViewers)
        if (id.split(':').first case final user when user != session.account.id)
          "${session.nameOf(user)}'s",
    };
    if (names.isEmpty) return const SizedBox.shrink();
    final colour = context.palette.listText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.podcasts, size: 16, color: colour),
        Flexible(
          child: Text(
            'Viewers hear ${names.join(' and ')} microphone',
            style: TextStyle(fontSize: 14, color: colour),
          ),
        ),
      ],
    );
  }
}
