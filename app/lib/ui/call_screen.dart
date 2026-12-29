import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import 'device_picker.dart';
import 'share_dialog.dart';

class CallScreen extends StatelessWidget {
  const CallScreen({super.key, required this.calls, required this.state});

  final CallService calls;
  final CallState state;

  Future<void> _attempt(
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

  Future<void> _share(BuildContext context) async {
    final choice = await showDialog<ShareChoice>(
      context: context,
      builder: (_) => ShareDialog(calls: calls),
    );
    if (choice == null || !context.mounted) return;
    await _attempt(
      context,
      () => calls.startShare(
        choice.source,
        frameRate: choice.frameRate,
        width: choice.width,
        height: choice.height,
        maxKbps: choice.maxKbps,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSharing = state.shares.any((share) => share.isMine);
    final canShare = calls.shareSupport.screens || calls.shareSupport.windows;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          state.phase == CallPhase.reconnecting ? 'Reconnecting…' : 'In a call',
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            for (final share in state.shares)
              Expanded(
                flex: 3,
                child: share.isEncrypted
                    ? calls.pictureOf(share)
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
                    ListTile(
                      leading: Icon(
                        person.isMuted ? Icons.mic_off : Icons.mic,
                        semanticLabel: person.isMuted
                            ? 'Muted'
                            : 'Microphone on',
                      ),
                      title: Text(
                        person.isMe ? '${person.name} (you)' : person.name,
                      ),
                      subtitle: Text(switch (person) {
                        CallPerson(isEncrypted: true) => 'Encrypted',
                        CallPerson(isSilent: true, isMe: false) =>
                          'No sound from them yet',
                        _ => 'Blocked until encryption is checked',
                      }),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DevicePicker(
                    label: 'Microphone',
                    load: calls.microphones,
                    onPicked: (device) =>
                        _attempt(context, () => calls.useMicrophone(device)),
                  ),
                  DevicePicker(
                    label: 'Speaker',
                    load: calls.speakers,
                    onPicked: (device) =>
                        _attempt(context, () => calls.useSpeaker(device)),
                  ),
                  FilledButton.tonal(
                    onPressed: () =>
                        _attempt(context, () => calls.setMuted(!state.isMuted)),
                    child: Text(state.isMuted ? 'Unmute' : 'Mute'),
                  ),
                  if (isSharing)
                    FilledButton.tonal(
                      onPressed: () => _attempt(context, calls.stopShare),
                      child: const Text('Stop sharing'),
                    )
                  else if (canShare)
                    FilledButton.tonal(
                      onPressed: () => _share(context),
                      child: const Text('Share screen'),
                    ),
                  FilledButton(
                    onPressed: () => _attempt(context, calls.leave),
                    child: const Text('Leave'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
