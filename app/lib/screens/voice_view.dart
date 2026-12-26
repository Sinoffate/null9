import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../permissions/timeouts.dart';
import '../state/call_volumes.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/device_picker.dart';
import 'call_bar.dart';
import 'parts.dart';

/// A voice channel: a way in, or the people and screens in the call.
class VoiceView extends StatelessWidget {
  const VoiceView({
    super.key,
    required this.session,
    required this.channel,
    required this.volumes,
  });

  final Session session;
  final Channel channel;
  final CallVolumes volumes;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.calls.state,
    builder: (context, state, _) => session.callChannel?.id == channel.id
        ? _InCall(session: session, state: state, volumes: volumes)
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
    required this.volumes,
  });

  final Session session;
  final CallState state;
  final CallVolumes volumes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final calls = session.calls;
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
                  _Person(
                    person: person,
                    isDeafened: person.isMe && state.isDeafened,
                    volumes: volumes,
                  ),
              ],
            ),
          ),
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
}

class _Person extends StatelessWidget {
  const _Person({
    required this.person,
    required this.isDeafened,
    required this.volumes,
  });

  final CallPerson person;

  /// Known only for this device.
  final bool isDeafened;
  final CallVolumes volumes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTalking = person.isTalking && !person.isMuted;
    final volume = (person.volume * 100).round();
    final about = [
      if (isTalking) 'Talking',
      if (isDeafened) 'Deafened' else if (person.isMuted) 'Muted',
      if (!person.isEncrypted && !person.isMuted)
        'Blocked until encryption is checked',
      if (volume != 100) 'Volume $volume%',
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
                  person.isMe ? '${person.name} (you)' : person.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  about,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          if (!person.isMe)
            IconButton(
              tooltip: 'Volume of ${person.name}, for you',
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _VolumeDialog(person: person, volumes: volumes),
              ),
              icon: Icon(
                person.volume == 0
                    ? Icons.volume_off_outlined
                    : Icons.volume_up_outlined,
              ),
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
