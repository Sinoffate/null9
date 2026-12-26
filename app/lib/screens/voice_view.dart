import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_access.dart';
import '../call/call_service.dart';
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
        ? _InCall(session: session, state: state)
        : _Join(session: session, channel: channel, notice: state.notice),
  );
}

class _Join extends StatefulWidget {
  const _Join({required this.session, required this.channel, this.notice});

  final Session session;
  final Channel channel;

  /// Why the last call ended.
  final String? notice;

  @override
  State<_Join> createState() => _JoinState();
}

class _JoinState extends State<_Join> {
  final _testKey = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _testKey.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.joinCall(widget.channel, testKey: _testKey.text);
    } on ApiException catch (error) {
      _problem = error.message;
    } on CallAccessException catch (error) {
      _problem = error.message;
    } on CallException catch (error) {
      _problem = error.message;
    }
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
              if (widget.notice case final notice?) Note(text: notice),
              if (!mayConnect)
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
                if (_problem case final problem?) Problem(problem),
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
  const _InCall({required this.session, required this.state});

  final Session session;
  final CallState state;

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
                                  if (person.isMuted) 'Muted',
                                  if (!person.isEncrypted)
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
                      ],
                    ),
                  ),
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
