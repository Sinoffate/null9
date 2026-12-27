import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../recording/record_dialog.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../soundboard/board_sound.dart';
import '../soundboard/soundboard.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/share_dialog.dart';
import '../voice_input/voice_input.dart';
import '../voice_input/voice_settings.dart';
import '../whispers/whisper_parts.dart';
import '../whispers/whisper_windows.dart';
import '../whispers/whispers.dart';
import 'encryption_sign.dart';
import 'parts.dart';
import 'priority_parts.dart';
import 'who_is_here.dart';

bool canShare(CallService calls) =>
    calls.shareSupport.screens || calls.shareSupport.windows;

/// Runs [action] and shows why it did not work out.
Future<void> attemptCall(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on CallException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
  }
}

Future<void> pickShare(BuildContext context, Session session) async {
  final choice = await showDialog<ShareChoice>(
    context: context,
    builder: (_) => ShareDialog(
      calls: session.calls,
      limits: session.shareLimits,
      limitsInWords: _inWords(session.screenLimits),
      sendTest: session.api.testUpload,
    ),
  );
  if (choice == null || !context.mounted) return;
  await attemptCall(
    context,
    () => session.calls.startShare(
      choice.source,
      frameRate: choice.frameRate,
      height: choice.height,
      maxKbps: choice.maxKbps,
    ),
  );
}

String? _inWords(ScreenLimits limits) {
  final all = [
    if (limits.maxHeight case final height?) '$height lines',
    if (limits.maxFps case final rate?) '$rate frames per second',
    if (limits.maxKbps case final rate?) '$rate kilobits per second',
  ];
  return all.isEmpty
      ? null
      : 'This server allows at most ${all.join(', ')}. Anything above that is '
            'lowered.';
}

/// What a person can do to their call right now, by a button or by a hotkey. Null is what
/// they can't do.
class CallActions {
  CallActions(this._context, this._session, this._priority);

  final BuildContext _context;
  final Session _session;
  final PrioritySpeakers _priority;

  CallService get _calls => _session.calls;
  CallState get _state => _calls.state.value;

  /// While joining, this decides how the call begins.
  bool get _hasSound => _state.phase != CallPhase.idle;

  /// Whether the server lets them talk. A moderator can take that away.
  bool get maySpeak =>
      _state.maySpeak && !(_session.callChannel?.isMutedHere ?? false);

  Future<void> Function()? get mute =>
      _hasSound && maySpeak ? () => attemptCall(_context, _toggleMute) : null;

  Future<void> _toggleMute() async {
    final state = _state;
    // Nobody means to talk to people they can't hear.
    if (state.isDeafened) await _calls.setDeafened(false);
    await _calls.setMuted(!state.isMuted);
  }

  Future<void> Function()? get deafen => _hasSound
      ? () =>
            attemptCall(_context, () => _calls.setDeafened(!_state.isDeafened))
      : null;

  bool get isSharing => _state.shares.any((share) => share.isMine);

  Future<void> Function()? get stopSharing =>
      isSharing ? () => attemptCall(_context, _calls.stopShare) : null;

  /// Asks what to share. Nothing is shared before the person chooses.
  Future<void> Function()? get share =>
      _state.phase == CallPhase.inCall && !isSharing && canShare(_calls)
      ? () => pickShare(_context, _session)
      : null;

  /// Turns "priority speaker" on or off. Leaving the call turns it off too.
  Future<void> Function()? get priority =>
      _hasSound && (_priority.isAllowed || _priority.isOn)
      ? _togglePriority
      : null;

  Future<void> _togglePriority() async {
    final messenger = ScaffoldMessenger.of(_context);
    if (await _priority.toggle() case final problem?) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  /// Asks first, and then records the call on this device.
  Future<void> Function()? recordWith(Recordings recordings) =>
      _state.phase == CallPhase.inCall &&
          _calls.canRecord &&
          recordings.own == null &&
          _session.mayRecordCall
      ? () => _record(recordings)
      : null;

  Future<void> _record(Recordings recordings) async {
    final channel = _session.callChannel;
    if (channel == null ||
        !await askToRecord(_context, recordings, channel.name)) {
      return;
    }
    // They can have left the call, or joined another, before they pressed the button.
    if (!_context.mounted || _session.callChannel?.id != channel.id) return;
    await attemptCall(_context, recordings.start);
  }

  /// Plays one of this person's sounds, or stops it if it plays already.
  Future<void> Function(BoardSound sound)? playOn(Soundboard board) =>
      _state.phase == CallPhase.inCall && maySpeak
      ? (sound) => attemptCall(_context, () => board.press(sound))
      : null;

  Future<void> leave() => attemptCall(_context, _session.leaveCall);
}

/// The call this device is in. It stays on screen whatever else is open.
class CallBar extends StatelessWidget {
  const CallBar({
    super.key,
    required this.session,
    required this.priority,
    required this.recordings,
    required this.onOpen,
    this.onSoundboard,
    this.soundboardKey,
    this.whispers,
    this.isPhone = false,
    this.isCallOpen = true,
  });

  final Session session;
  final PrioritySpeakers priority;
  final Recordings recordings;

  /// Opens the voice channel.
  final VoidCallback onOpen;

  /// Opens or closes the soundboard. Null where there is none.
  final VoidCallback? onSoundboard;

  /// The key that does the same.
  final String? soundboardKey;

  /// Null on a phone.
  final Whispers? whispers;
  final bool isPhone;

  /// Whether the call itself is on screen, with the button to talk.
  final bool isCallOpen;

  @override
  Widget build(BuildContext context) {
    final channel = session.callChannel;
    if (channel == null) return const SizedBox.shrink();
    final palette = context.palette;
    final calls = session.calls;
    return ListenableBuilder(
      listenable: Listenable.merge([
        calls.state,
        priority,
        recordings,
        whispers,
      ]),
      builder: (context, _) {
        final state = calls.state.value;
        final isIn = state.phase == CallPhase.inCall;
        final actions = CallActions(context, session, priority);
        final maySpeak = actions.maySpeak;
        final watch = state.shares
            .where((share) => !share.isMine && share.isEncrypted)
            .firstOrNull;
        final isJoining =
            state.phase == CallPhase.joining || state.phase == CallPhase.idle;
        final title = switch (state.phase) {
          CallPhase.reconnecting => 'Reconnecting to ${channel.name}',
          CallPhase.inCall => 'In ${channel.name}',
          _ => 'Joining ${channel.name}',
        };
        final buttons = [
          _CallButton(
            icon: state.isMuted
                ? Icons.mic_off_outlined
                : state.isMicrophoneOpen
                ? Icons.mic
                : Icons.mic_none,
            text: !maySpeak
                ? 'Muted'
                : state.isMuted
                ? 'Unmute'
                : 'Mute',
            label: maySpeak ? null : session.muteReason(channel),
            back: state.isMuted ? palette.accent : palette.selection,
            front: state.isMuted ? palette.onAccent : palette.listText,
            onTap: actions.mute,
          ),
          _CallButton(
            icon: state.isDeafened
                ? Icons.headset_off_outlined
                : Icons.headset_outlined,
            text: state.isDeafened ? 'Undeafen' : 'Deafen',
            label: state.isDeafened
                ? 'Undeafen, to hear the call again, and be heard unless you were '
                      'muted before'
                : 'Deafen, to hear nothing and be muted',
            back: state.isDeafened ? palette.accent : palette.selection,
            front: state.isDeafened ? palette.onAccent : palette.listText,
            onTap: actions.deafen,
          ),
          if (!isPhone && canShare(calls))
            if (actions.isSharing)
              _CallButton(
                icon: Icons.stop_screen_share_outlined,
                text: 'Stop',
                label: 'Stop sharing',
                back: palette.accent,
                front: palette.onAccent,
                onTap: actions.stopSharing,
              )
            else
              _CallButton(
                icon: Icons.monitor,
                text: 'Share',
                label: 'Share your screen',
                back: palette.selection,
                front: palette.listText,
                onTap: actions.share,
              ),
          _CallButton(
            icon: Icons.logout,
            text: isJoining ? 'Cancel' : 'Leave',
            label: isJoining ? 'Cancel joining' : 'Leave call',
            back: palette.leave,
            front: palette.onLeave,
            onTap: actions.leave,
          ),
        ];

        /// The same way in for a finger. A screen reader finds it on the title.
        Widget opens(Widget child) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onOpen,
          child: child,
        );
        final togglePriority = actions.priority;
        final openSoundboard = isIn ? onSoundboard : null;
        final mayAskToRecord =
            isIn && calls.canRecord && recordings.own == null;
        final hasWhispers = isIn && (whispers?.inCall.isNotEmpty ?? false);
        final more =
            togglePriority == null &&
                openSoundboard == null &&
                !mayAskToRecord &&
                !hasWhispers
            ? null
            : _MoreButton(
                isPriority: priority.isOn,
                togglePriority: togglePriority,
                openSoundboard: openSoundboard,
                soundboardKey: soundboardKey,
                openWhispers: hasWhispers ? () => showWhoHears(context) : null,
                offersRecording: mayAskToRecord,
                record: actions.recordWith(recordings),
              );
        final about = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onOpen,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: isPhone ? 48 : 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: palette.listText,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!isPhone) ?more,
              ],
            ),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                EncryptionSign(
                  state: state,
                  onTap: () => showWhoIsHere(context),
                ),
                WhoSign(checks: session.codeChecks),
              ],
            ),
            if (isIn)
              opens(
                maySpeak
                    ? MicrophoneSign(
                        voice: session.voice,
                        state: state,
                        isCallOpen: isCallOpen,
                      )
                    : Text(
                        session.muteReason(channel),
                        style: TextStyle(fontSize: 14, color: palette.listText),
                      ),
              ),
            if (whispers case final whispers? when isIn)
              WhisperReady(whispers: whispers),
            ArrivalNews(checks: session.codeChecks),
            if (priority.isOn)
              PrioritySign(
                'You are a priority speaker',
                colour: palette.listAccent,
              ),
            // Beside the title it would leave no room for the words.
            if (isPhone) ?more,
          ],
        );
        final recorded = recordings.isShown
            ? RecordingPanel(recordings: recordings)
            : null;
        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Your call',
          child: Material(
            color: palette.bar,
            child: Padding(
              padding: const EdgeInsets.all(14),
              // Beside the buttons, large text would get one word to a line.
              child: isPhone && !hasLargeText(context)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        ?recorded,
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(child: about),
                            for (final button in buttons)
                              SizedBox(width: 66, child: button),
                          ],
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        if (isPhone)
                          // The channel above needs some of the screen too.
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight:
                                  MediaQuery.sizeOf(context).height * 0.22,
                            ),
                            child: SingleChildScrollView(child: about),
                          )
                        else
                          about,
                        if (whispers case final whispers?
                            when whispers.held != null)
                          WhisperPanel(whispers: whispers, session: session),
                        ?recorded,
                        if (watch != null && !isPhone)
                          FilledButton.icon(
                            onPressed: onOpen,
                            icon: const Icon(Icons.monitor),
                            label: Text("Watch ${watch.name}'s screen"),
                          ),
                        Row(
                          spacing: 6,
                          children: [
                            for (final button in buttons)
                              Expanded(child: button),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Everything else to do in a call. What this person can't use is left out.
class _MoreButton extends StatelessWidget {
  const _MoreButton({
    required this.isPriority,
    required this.togglePriority,
    required this.openSoundboard,
    required this.soundboardKey,
    required this.openWhispers,
    required this.offersRecording,
    required this.record,
  });

  final bool isPriority;
  final VoidCallback? togglePriority;
  final VoidCallback? openSoundboard;
  final String? soundboardKey;
  final VoidCallback? openWhispers;
  final bool offersRecording;

  /// Null where the server asks people not to.
  final VoidCallback? record;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MenuAnchor(
      // Beside the button, so that it does not cover the one to leave.
      style: const MenuStyle(alignment: AlignmentDirectional.topEnd),
      menuChildren: [
        if (openSoundboard case final open?)
          MenuItemButton(
            leadingIcon: const Icon(Icons.play_circle_outline),
            trailingIcon: switch (soundboardKey) {
              final key? => Text(key),
              null => null,
            },
            onPressed: open,
            child: const Text('Soundboard'),
          ),
        if (togglePriority case final toggle?)
          Semantics(
            toggled: isPriority,
            child: MenuItemButton(
              leadingIcon: const Icon(Icons.star_outline),
              trailingIcon: Text(isPriority ? 'On' : 'Off'),
              onPressed: toggle,
              child: const Text('Priority speaker'),
            ),
          ),
        if (openWhispers case final open?)
          MenuItemButton(
            leadingIcon: const Icon(whisperIcon),
            onPressed: open,
            child: const Text('Who hears your whispers'),
          ),
        if (offersRecording)
          MenuItemButton(
            leadingIcon: const Icon(Icons.radio_button_checked),
            onPressed: record,
            child: record != null
                ? const Text('Record this call')
                : const Text(
                    'Recording is off.\n'
                    'This server asks people not to record.',
                  ),
          ),
      ],
      builder: (context, menu, _) => FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: palette.selection,
          foregroundColor: palette.listText,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz, size: 18),
        label: const Text('More', semanticsLabel: 'More for this call'),
      ),
    );
  }
}

/// Says whether others hear this device now, and if not, what it takes.
class MicrophoneSign extends StatelessWidget {
  const MicrophoneSign({
    super.key,
    required this.voice,
    required this.state,
    this.isCallOpen = true,
  });

  final VoiceInput voice;
  final CallState state;
  final bool isCallOpen;

  static const noSound = 'Your microphone gives no sound';

  String get _text {
    if (state.microphoneProblem case final problem?) return problem.short;
    if (state.isMuted) return 'You are muted';
    if (_isSilent) return noSound;
    if (state.isMicrophoneOpen) return 'Others hear you';
    final settings = voice.settings;
    if (settings.mode == VoiceMode.voiceActivation) {
      return 'Opens when you speak';
    }
    if (voice.usesButton) {
      return isCallOpen ? 'Hold to talk' : 'Open the call to talk';
    }
    final key = settings.talkKey;
    if (key == null) return 'Choose a key to talk in the settings';
    return switch (voice.keyResult) {
      null => 'Getting your talk key ready',
      Watching(:final chosenByDesktop) =>
        'Hold ${chosenByDesktop ?? key.label} to talk',
      _ => 'Your talk key does not work. See the settings',
    };
  }

  bool get _isSilent =>
      state.people.any((person) => person.isMe && person.isSilent);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final now = _line(
        context,
        _text,
        isOpen: state.isMicrophoneOpen && !state.isMuted && !_isSilent,
      );
      if (!voice.usesButton) return now;
      // Keeps the room of the longest, or the button to talk would move under the finger
      // when this changes.
      return IndexedStack(
        children: [
          now,
          _line(context, 'Others hear you', isOpen: true),
          _line(context, 'You are muted', isOpen: false),
        ],
      );
    },
  );

  Widget _line(BuildContext context, String text, {required bool isOpen}) {
    final palette = context.palette;
    final colour = isOpen ? palette.listAccent : palette.listText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(
          isOpen ? Icons.mic : Icons.mic_off_outlined,
          size: 16,
          color: colour,
        ),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              color: colour,
              fontWeight: isOpen ? FontWeight.bold : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.icon,
    required this.text,
    required this.back,
    required this.front,
    required this.onTap,
    this.label,
  });

  final IconData icon;
  final String text;
  final String? label;
  final Color back;
  final Color front;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: back,
      foregroundColor: front,
      disabledBackgroundColor: Colors.transparent,
      disabledForegroundColor: context.palette.listMuted,
      side: onTap == null ? BorderSide(color: context.palette.selection) : null,
      padding: const EdgeInsets.symmetric(vertical: 6),
      minimumSize: const Size(48, 52),
    ),
    onPressed: onTap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            semanticsLabel: label,
            maxLines: 1,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.normal),
          ),
        ),
      ],
    ),
  );
}
