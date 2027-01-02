import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../interfaces/interface_host.dart';
import '../interfaces/scene_people.dart';
import '../interfaces/scene_rooms.dart';
import '../permissions/ranks.dart';
import '../recording/recording_parts.dart';
import '../screens/call_bar.dart';
import '../screens/encryption_sign.dart';
import '../screens/parts.dart';
import '../screens/who_is_here.dart';
import '../theme/palette.dart';
import '../voice_input/voice_settings.dart';
import 'big_screen.dart';
import 'big_shell.dart';
import 'pad_sign.dart';
import 'pads.dart';
import 'pick.dart';

/// What stands at the right of every page and every question: the way to "More", and the
/// call. While the person is in none, it tells about the channel that is selected.
class BigSide extends StatelessWidget {
  const BigSide({
    super.key,
    required this.host,
    required this.screen,
    required this.lookedAt,
    required this.onMore,
    required this.onWho,
    required this.onNormal,
  });

  final InterfaceHost host;
  final BigScreen screen;
  final Channel? lookedAt;
  final VoidCallback onMore;

  /// Shows who is in the call, with everything about the encryption.
  final VoidCallback onWho;
  final VoidCallback onNormal;

  @override
  Widget build(BuildContext context) {
    final session = host.session;
    final calls = session.calls;
    return ListenableBuilder(
      listenable: Listenable.merge([
        session,
        session.talking,
        session.voice,
        host.recordings,
        calls.streaming.state,
        calls.viewerVoice.state,
      ]),
      builder: (context, _) {
        final channel = session.callChannel;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _top(context),
            Expanded(
              child: channel != null
                  ? _call(context, channel)
                  : lookedAt == null || session.server == null
                  ? const SizedBox.shrink()
                  : _look(context, lookedAt!),
            ),
            ..._own(context),
          ],
        );
      },
    );
  }

  Widget _top(BuildContext context) {
    final palette = context.palette;
    final more = Pick(
      label: 'More',
      minHeight: 52,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      colour: palette.selection,
      ink: palette.listText,
      onSelect: onMore,
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Icon(Icons.more_horiz, size: 24),
          Text(
            'More',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 14,
      children: [
        // Whoever has a mouse or a finger on the screen gets the usual button.
        if (screen.device == BigDevice.mouse)
          Flexible(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: palette.selection,
                foregroundColor: palette.listText,
                minimumSize: const Size(64, 52),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                textStyle: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onPressed: onNormal,
              child: const Text(
                'Normal view',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
        else
          const Flexible(
            child: FittedBox(fit: BoxFit.scaleDown, child: BigClock()),
          ),
        more,
      ],
    );
  }

  // Before joining

  Widget _look(BuildContext context, Channel channel) {
    final palette = context.palette;
    final callers = sceneCallers(host, channel);
    final recorders = recordersInWords(host, channel, callers);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line, width: 2),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Text(
            channel.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: palette.heading(28),
          ),
          Expanded(
            child: ListView(
              children: [
                if (callers.isEmpty)
                  Text(
                    'Nobody is here',
                    style: TextStyle(fontSize: 22, color: palette.muted),
                  ),
                for (final one in callers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _Caller(host: host, caller: one),
                  ),
              ],
            ),
          ),
          Text(
            recorders ?? _whatTheMicrophoneDoes(channel),
            style: TextStyle(
              fontSize: 20,
              height: 1.3,
              color: recorders == null ? palette.muted : palette.danger,
            ),
          ),
        ],
      ),
    );
  }

  String _whatTheMicrophoneDoes(Channel channel) {
    if (channel.isTakenOut || !channel.may('connect')) {
      return 'Ask someone who manages the server to let you in.';
    }
    if (screen.settings.isTv) return 'On a TV you only listen.';
    if (channel.isMutedHere || !channel.may('speak')) {
      return 'You only listen here. ${host.session.muteReason(channel)}.';
    }
    return switch (host.session.voice.settings.mode) {
      VoiceMode.pushToTalk =>
        'After joining, you are heard only while you hold to talk.',
      VoiceMode.voiceActivation =>
        'After joining, others hear you when you speak.',
    };
  }

  // In the call

  Widget _call(BuildContext context, Channel channel) {
    final session = host.session;
    final palette = context.palette;
    final state = session.calls.state.value;
    final data = MediaQuery.of(context);
    final title = switch (state.phase) {
      CallPhase.idle || CallPhase.joining => 'Joining ${channel.name}',
      CallPhase.reconnecting => 'Reconnecting to ${channel.name}',
      CallPhase.inCall => 'In ${channel.name}',
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.list,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Expanded(
            child: SingleChildScrollView(
              // Room for the second line around the selection.
              padding: const EdgeInsets.all(6),
              // The signs are those of the normal view, so that they can't say anything
              // else.
              child: MediaQuery(
                data: data.copyWith(
                  textScaler: LargerText(data.textScaler, BigShell.textScale),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: palette.heading(20, colour: palette.listText),
                      ),
                    ),
                    // Nothing is more important than these, so nothing is above them.
                    if (host.recordings.isShown)
                      RecordingPanel(recordings: host.recordings),
                    WhoSign(checks: session.codeChecks, onTap: onWho),
                    EncryptionSign(state: state, onTap: onWho),
                    if (state.phase == CallPhase.inCall)
                      MicrophoneSign(voice: session.voice, state: state),
                    if (!host.call.maySpeak && state.phase == CallPhase.inCall)
                      Text(
                        session.muteReason(channel),
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.listDanger,
                        ),
                      ),
                    ArrivalNews(checks: session.codeChecks),
                  ],
                ),
              ),
            ),
          ),
          for (final one in bigControls(host, screen, channel))
            BigControl(control: one, screen: screen),
        ],
      ),
    );
  }

  /// What the person sends besides their voice, with a way to stop it. They may have begun
  /// it in the normal view.
  List<Widget> _own(BuildContext context) {
    final session = host.session;
    final calls = session.calls;
    final palette = context.palette;
    Widget stop(String words, String button, VoidCallback onStop) => Pick(
      label: '$words. $button',
      minHeight: 64,
      colour: palette.accent,
      ink: palette.onAccent,
      hint: button,
      onSelect: onStop,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            button,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          Text(words, style: const TextStyle(fontSize: 20)),
        ],
      ),
    );
    return [
      if (host.call.stopSharing case final onStop?)
        stop('You share a screen', 'Stop sharing', () => unawaited(onStop())),
      if (host.call.stopCamera case final onStop?)
        stop('Others see you', 'Stop camera', () => unawaited(onStop())),
      if (calls.streaming.state.value.isOn)
        stop(
          'You are streaming',
          'Stop streaming',
          () => unawaited(calls.streaming.stop()),
        ),
      if (calls.viewerVoice.state.value.isOn)
        stop(
          'Viewers can hear you',
          'Turn that off',
          calls.viewerVoice.turnOff,
        ),
    ];
  }
}

/// Mute, deafen and leave, as every other view has them. Someone who holds something to talk
/// has that in the place of mute.
List<BigCallControl> bigControls(
  InterfaceHost host,
  BigScreen screen,
  Channel channel,
) {
  final home = screen.home;
  final holds = home?.holdsToTalk ?? false;
  return [
    for (final one in callControls(
      host.call,
      host.session,
      channel,
      hasShare: false,
      hasCamera: false,
    ))
      if (one.command.endsWith('mute') && holds)
        (
          control: one,
          button: PadButton.mute,
          onHold: home?.hold,
          onLetGo: home?.letGo,
        )
      else
        (
          control: one,
          button: one.isLeave
              ? null
              : one.command.endsWith('mute')
              ? PadButton.mute
              : PadButton.deafen,
          onHold: null,
          onLetGo: null,
        ),
  ];
}

typedef BigCallControl = ({
  CallControl control,

  /// The button of a gamepad that does the same.
  PadButton? button,
  void Function(bool isHeld)? onHold,
  VoidCallback? onLetGo,
});

/// One of [bigControls].
class BigControl extends StatelessWidget {
  const BigControl({
    super.key,
    required this.control,
    required this.screen,
    this.isShort = false,
  });

  final BigCallControl control;
  final BigScreen screen;

  /// Whether it stands beside others, without the sign of its button.
  final bool isShort;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (:control, :button, :onHold, :onLetGo) = this.control;
    final (back, front) = control.isLeave
        ? (palette.leave, palette.onLeave)
        : control.isOn
        ? (palette.accent, palette.onAccent)
        : (palette.selection, palette.listText);
    final text = onHold == null ? control.text : 'Hold to talk';
    // A screen reader hears first what the button does.
    final spoken = onHold == null
        ? control.label ?? control.text
        : 'Mute is off. Hold to talk';
    return Pick(
      label: spoken,
      colour: back,
      ink: front,
      minHeight: isShort ? 64 : 62,
      padding: EdgeInsets.symmetric(horizontal: isShort ? 18 : 24, vertical: 8),
      hint: text,
      onSelect: onHold == null ? control.onTap : null,
      onHold: onHold,
      onLetGo: onLetGo,
      child: Builder(
        builder: (context) => Row(
          mainAxisSize: isShort ? MainAxisSize.min : MainAxisSize.max,
          spacing: 14,
          children: [
            Icon(onHold == null ? control.icon : Icons.mic_none),
            Flexible(
              fit: isShort ? FlexFit.loose : FlexFit.tight,
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (button != null && !isShort && screen.device == BigDevice.pad)
              PadSign(
                button: button,
                screen: screen,
                colour: PickInk.of(context, front),
              ),
          ],
        ),
      ),
    );
  }
}

class _Caller extends StatelessWidget {
  const _Caller({required this.host, required this.caller});

  final InterfaceHost host;
  final SceneCaller caller;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = palette.roleOnMain(
      host.session.colourRoleOf(caller.id)?.color,
    );
    return Semantics(
      label: caller.inWords,
      excludeSemantics: true,
      child: Row(
        spacing: 14,
        children: [
          Avatar(id: caller.id, name: caller.name, size: 42),
          Expanded(
            child: Text(
              caller.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 24, color: colour ?? palette.text),
            ),
          ),
          if (caller.isTalking)
            Icon(Icons.graphic_eq, size: 26, color: palette.warning),
          CallerSigns(caller),
        ],
      ),
    );
  }
}

/// The time, which a program that fills the screen hides otherwise.
/// The time, as the device writes it.
class BigClock extends StatefulWidget {
  const BigClock({super.key});

  @override
  State<BigClock> createState() => _BigClockState();
}

class _BigClockState extends State<BigClock> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 10), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.now(),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    ),
    style: TextStyle(fontSize: 22, color: context.palette.muted),
  );
}
