import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../permissions/call_moderation.dart';
import '../permissions/parts.dart' show attempt;
import '../permissions/person_menu.dart';
import '../permissions/timeouts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/device_picker.dart';
import 'call_bar.dart';
import 'parts.dart';

/// A voice channel: a way in, or the people and screens in the call.
class VoiceView extends StatelessWidget {
  const VoiceView({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.calls.state,
    builder: (context, state, _) => session.callChannel?.id == channel.id
        ? _InCall(session: session, state: state, channel: channel)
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
  final _testKey = TextEditingController();
  bool _isBusy = false;

  @override
  void dispose() {
    _testKey.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    await widget.session.joinCall(widget.channel, testKey: _testKey.text);
    if (mounted) setState(() => _isBusy = false);
  }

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
                  'Calls are for testing only for now. Everyone types the same '
                  'test key, which encrypts the call. Agree on it somewhere '
                  'other than Null9.',
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
                LabelledField(
                  label: 'Test key, at least 16 characters',
                  controller: _testKey,
                  isSecret: true,
                  isEnabled: !_isBusy,
                  onSubmitted: _join,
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
  });

  final Session session;
  final Channel channel;
  final CallState state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final calls = session.calls;
    final callers = session.callers(channel.id);
    final maySpeak = state.maySpeak && !channel.isMutedHere;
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
                for (final person in state.people)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      spacing: 14,
                      children: [
                        Avatar(id: _userId(person), name: person.name),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                person.isMe
                                    ? '${person.name} (you)'
                                    : person.name,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                [
                                  if (person.isMe && !maySpeak)
                                    session.muteReason(channel)
                                  else if (callers[_userId(person)]?.isMuted ??
                                      false)
                                    'Muted by a moderator'
                                  else if (person.isMuted)
                                    'Muted',
                                  if (CallLimits.isFor(channel) &&
                                      (callers[_userId(person)]
                                              ?.isBeingRemoved ??
                                          false))
                                    'Not yet removed',
                                  if (!person.isEncrypted &&
                                      !person.isOnlyListening)
                                    'Blocked until encryption is checked',
                                ].join('. '),
                                style: TextStyle(
                                  fontSize: 14,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!person.isMe)
                          PersonMenu(
                            session: session,
                            userId: _userId(person),
                            call: channel,
                          ),
                      ],
                    ),
                  ),
                CallLimits(session: session, channel: channel),
              ],
            ),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              DevicePicker(
                label: 'Microphone',
                load: calls.microphones,
                onPicked: (device) =>
                    attemptCall(context, () => calls.useMicrophone(device)),
              ),
              DevicePicker(
                label: 'Speaker',
                load: calls.speakers,
                onPicked: (device) =>
                    attemptCall(context, () => calls.useSpeaker(device)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// A call names each device `<user id>:<session id>`.
  static String _userId(CallPerson person) => person.id.split(':').first;
}
