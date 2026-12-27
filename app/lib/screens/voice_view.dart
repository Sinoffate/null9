import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../permissions/call_moderation.dart';
import '../permissions/parts.dart' show attempt;
import '../permissions/person_menu.dart';
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../state/call_volumes.dart';
import '../state/code_checks.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/device_picker.dart';
import 'call_bar.dart' show canShare;
import 'hold_to_talk.dart';
import 'microphone_note.dart';
import 'parts.dart';
import 'priority_parts.dart';
import '../soundboard/soundboard_scope.dart';

/// A voice channel: a way in, or the people and screens in the call.
class VoiceView extends StatelessWidget {
  const VoiceView({
    super.key,
    required this.session,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
  });

  final Session session;
  final Channel channel;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session.calls.state, recordings]),
    builder: (context, _) => session.callChannel?.id == channel.id
        ? _InCall(
            session: session,
            state: session.calls.state.value,
            channel: channel,
            volumes: volumes,
            priority: priority,
            recordings: recordings,
          )
        : _Join(session: session, channel: channel),
  );
}

class _Join extends StatefulWidget {
  const _Join({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_Join> createState() => _JoinState();
}

class _JoinState extends State<_Join> {
  bool _isBusy = false;

  Future<void> _join() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    await widget.session.joinCall(widget.channel);
    if (mounted) setState(() => _isBusy = false);
  }

  List<String> get _recorders => [
    for (final MapEntry(key: id, value: caller)
        in widget.session.callers(widget.channel.id).entries)
      if (caller.isRecording) widget.session.nameOf(id),
  ];

  @override
  Widget build(BuildContext context) {
    final mayConnect = widget.channel.may('connect');
    final other = widget.session.callChannel;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 448),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (widget.session.server?.timedOutUntil case final until?)
                TimeoutNote(until: until)
              else if (widget.channel.isTakenOut)
                Note(
                  text:
                      'A moderator took you out of this call. You can come '
                      'back when one lets you in, or after the call has ended.',
                  action: OutlinedButton(
                    onPressed: () =>
                        attempt(context, widget.session, () async {}),
                    child: const Text('Try again'),
                  ),
                )
              else if (!mayConnect)
                const Text(
                  'You may not join calls here. Ask someone who manages the '
                  'server.',
                  style: TextStyle(fontSize: 16),
                )
              else ...[
                const Text(
                  'Calls are encrypted between the people in them.',
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
                if (_recorders case final names when names.isNotEmpty)
                  Note(
                    icon: Icons.radio_button_checked,
                    title:
                        '${namesInWords(names)} ${names.length == 1 ? 'is' : 'are'} recording this call.',
                    text: 'You join muted.',
                  ),
                FilledButton(
                  onPressed: _isBusy ? null : _join,
                  child: Text(
                    _isBusy
                        ? 'Joining…'
                        : other == null
                        ? 'Join call'
                        : 'Leave ${other.name} and join',
                  ),
                ),
              ],
              CallLimits(session: widget.session, channel: widget.channel),
            ],
          ),
        ),
      ),
    );
  }
}

class _InCall extends StatelessWidget {
  const _InCall({
    required this.session,
    required this.state,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
  });

  final Session session;
  final Channel channel;
  final CallState state;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final voice = session.voice;
    final calls = session.calls;
    final maySpeak = state.maySpeak && !channel.isMutedHere;
    final about = [
      if (state.delay case final delay?)
        Text(
          'Delay to the server and back: ${delay.inMilliseconds} ms',
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          DevicePicker(
            label: 'Microphone',
            load: calls.microphones,
            onPicked: (device) =>
                voice.change(voice.settings.withMicrophone(device.id)),
          ),
          DevicePicker(
            label: 'Speaker',
            load: calls.speakers,
            onPicked: (device) =>
                voice.change(voice.settings.withSpeaker(device.id)),
          ),
        ],
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (state.phase == CallPhase.reconnecting)
            const Note(
              text:
                  'Reconnecting. Sound and sharing start again by themselves '
                  'once encryption is checked.',
            ),
          if (state.phase == CallPhase.inCall && !maySpeak)
            Note(
              icon: Icons.mic_off_outlined,
              text:
                  '${session.muteReason(channel)}. You can still listen'
                  '${channel.may('share_screen') && canShare(calls) ? ', and share your screen without its sound' : ''}.'
                  '${channel.isMutedHere ? ' When this ends, you stay muted until you unmute yourself.' : ''}',
            ),
          for (final share in state.shares)
            Expanded(
              flex: 3,
              child: share.isEncrypted
                  ? Semantics(
                      label: share.isMine
                          ? 'Your shared screen'
                          : "${share.name}'s screen",
                      child: calls.pictureOf(share),
                    )
                  : Center(
                      child: Text(
                        'Checking encryption on what ${share.name} shares',
                      ),
                    ),
            ),
          Expanded(
            child: ListView(
              children: [
                if (state.microphoneProblem case final problem? when maySpeak)
                  MicrophoneNote(
                    calls: calls,
                    problem: problem,
                    isDeafened: state.isDeafened,
                  ),
                for (final person in state.people)
                  _Person(
                    session: session,
                    channel: channel,
                    person: person,
                    state: state,
                    volumes: volumes,
                    priority: priority,
                    recordings: recordings,
                    checks: session.codeChecks,
                  ),
                CallLimits(session: session, channel: channel),
                // The button to talk needs the room below the list.
                if (voice.usesButton)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        ...about,
                        if (hasLargeText(context)) TalkModeSwitch(voice: voice),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (!voice.usesButton) ...about,
          if (voice.usesButton) ...[
            TalkButton(
              voice: voice,
              state: state,
              refusal: maySpeak ? null : session.muteReason(channel),
            ),
            if (!hasLargeText(context))
              Padding(
                // So that a thumb does not hit it by accident.
                padding: const EdgeInsets.only(top: 4),
                child: Center(child: TalkModeSwitch(voice: voice)),
              ),
          ],
        ],
      ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    required this.session,
    required this.channel,
    required this.person,
    required this.state,
    required this.volumes,
    required this.priority,
    required this.recordings,
    required this.checks,
  });

  final Session session;
  final Channel channel;
  final CallPerson person;
  final CallState state;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final CodeChecks checks;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTalking = person.isTalking && !person.isMuted;
    final volume = (person.volume * 100).round();
    final isPriority = priority.isOne(person.userId);
    final caller = session.callers(channel.id)[person.userId];
    final maySpeak = state.maySpeak && !channel.isMutedHere;
    final about = [
      if (isTalking) 'Talking',
      // Known only for this device.
      if (person.isMe && state.isDeafened) 'Deafened',
      if (person.isMe && !maySpeak)
        session.muteReason(channel)
      else if (caller?.isMuted ?? false)
        'Muted by a moderator'
      else if (state.microphoneProblem case final problem? when person.isMe)
        problem.short
      else if (person.isMuted &&
          person.isConnected &&
          !(person.isMe && state.isDeafened))
        'Muted',
      if (CallLimits.isFor(channel) && (caller?.isBeingRemoved ?? false))
        'Not yet removed',
      if (!person.isConnected) 'Can listen, but is not connected',
      if (checks.code != null && person.deviceKey == null)
        'Cannot listen yet, no keys',
      if (checks.isNew(person)) 'New device',
      if (!person.isEncrypted && !person.isMuted)
        'Blocked until encryption is checked',
      if (recordings.isMissing(person.id)) 'Not recorded yet',
      if (volume != 100) 'Volume $volume%',
      if (state.isPriorityHeard &&
          !person.isMe &&
          !isPriority &&
          !person.isMuted)
        switch (priority.names) {
          [final name] => 'Quieter while $name talks',
          _ => 'Quieter while a priority speaker talks',
        },
    ].join('. ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 11,
        children: [
          // The ring takes its room all the time, so that nothing moves.
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                width: 3,
                color: isTalking ? palette.accent : Colors.transparent,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Avatar(id: person.userId, name: person.name),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  person.isMe ? '${person.name} (you)' : checks.nameOf(person),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: palette.roleOnMain(
                      session.colourRoleOf(person.userId)?.color,
                    ),
                  ),
                ),
                if (recordings.isRecording(person.userId))
                  RecordingMark(colour: palette.danger, fontSize: 14),
                if (person.isPlayingSound && person.volume > 0)
                  SoundSign('Playing a sound', colour: palette.warning),
                if (isPriority)
                  PrioritySign('Priority speaker', colour: palette.warning),
                Text(
                  about,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          if (!person.isMe)
            PersonMenu(
              session: session,
              userId: person.userId,
              call: channel,
              before: [
                MenuItemButton(
                  leadingIcon: Icon(
                    person.volume == 0
                        ? Icons.volume_off_outlined
                        : Icons.volume_up_outlined,
                  ),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) =>
                        _VolumeDialog(person: person, volumes: volumes),
                  ),
                  child: const Text('Volume for you'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _VolumeDialog extends StatefulWidget {
  const _VolumeDialog({required this.person, required this.volumes});

  final CallPerson person;
  final CallVolumes volumes;

  @override
  State<_VolumeDialog> createState() => _VolumeDialogState();
}

class _VolumeDialogState extends State<_VolumeDialog> {
  void _change(double volume) =>
      setState(() => widget.volumes.change(widget.person, volume));

  void _keep() => widget.volumes.keep(widget.person);

  @override
  Widget build(BuildContext context) {
    final volume = widget.volumes.of(widget.person);
    final text = '${(volume * 100).round()}%';
    return AlertDialog(
      title: Text('Volume of ${widget.person.name}'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('This changes only what you hear, in every call.'),
            Slider(
              value: volume,
              max: CallVolumes.loudest,
              divisions: 20,
              label: text,
              semanticFormatterCallback: (value) => '${(value * 100).round()}%',
              onChanged: _change,
              onChangeEnd: (_) => _keep(),
            ),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: volume == 1
              ? null
              : () {
                  _change(1);
                  _keep();
                },
          child: const Text('Back to normal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
