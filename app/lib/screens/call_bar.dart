import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../ui/share_dialog.dart';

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
    builder: (_) => ShareDialog(calls: session.calls),
  );
  if (choice == null || !context.mounted) return;
  final most = session.maxFps;
  final frameRate = most == null
      ? choice.frameRate
      : min(choice.frameRate, most);
  await attemptCall(
    context,
    () => session.calls.startShare(choice.source, frameRate: frameRate),
  );
}

/// The call this device is in. It stays on screen whatever else is open.
class CallBar extends StatelessWidget {
  const CallBar({
    super.key,
    required this.session,
    required this.onOpen,
    this.isPhone = false,
  });

  final Session session;

  /// Opens the voice channel.
  final VoidCallback onOpen;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final channel = session.callChannel;
    if (channel == null) return const SizedBox.shrink();
    final palette = context.palette;
    final calls = session.calls;
    return ValueListenableBuilder(
      valueListenable: calls.state,
      builder: (context, state, _) {
        final isIn = state.phase == CallPhase.inCall;
        final maySpeak = state.maySpeak && !channel.isMutedHere;
        final watch = state.shares
            .where((share) => !share.isMine && share.isEncrypted)
            .firstOrNull;
        final title = switch (state.phase) {
          CallPhase.reconnecting => 'Reconnecting to ${channel.name}',
          CallPhase.inCall => 'In ${channel.name}',
          _ => 'Joining ${channel.name}',
        };
        final buttons = [
          _CallButton(
            icon: state.isMuted ? Icons.mic_off_outlined : Icons.mic_none,
            text: !maySpeak
                ? 'Muted'
                : state.isMuted
                ? 'Unmute'
                : 'Mute',
            label: maySpeak ? null : session.muteReason(channel),
            back: state.isMuted ? palette.accent : palette.selection,
            front: state.isMuted ? palette.onAccent : palette.listText,
            // There is no microphone to mute yet while joining.
            onTap: state.phase == CallPhase.joining || !maySpeak
                ? null
                : () => attemptCall(
                    context,
                    () => calls.setMuted(!state.isMuted),
                  ),
          ),
          if (!isPhone && canShare(calls))
            if (state.shares.any((share) => share.isMine))
              _CallButton(
                icon: Icons.stop_screen_share_outlined,
                text: 'Stop',
                label: 'Stop sharing',
                back: palette.accent,
                front: palette.onAccent,
                onTap: () => attemptCall(context, calls.stopShare),
              )
            else
              _CallButton(
                icon: Icons.monitor,
                text: 'Share',
                label: 'Share your screen',
                back: palette.selection,
                front: palette.listText,
                onTap: isIn ? () => pickShare(context, session) : null,
              ),
          _CallButton(
            icon: Icons.logout,
            text: 'Leave',
            label: 'Leave call',
            back: palette.leave,
            front: palette.onLeave,
            onTap: () => attemptCall(context, session.leaveCall),
          ),
        ];
        final about = InkWell(
          onTap: onOpen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: palette.listText,
                ),
              ),
              if (isIn) EncryptionSign(state: state, colour: palette.listText),
              if (isIn && !maySpeak)
                Text(
                  session.muteReason(channel),
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
            ],
          ),
        );
        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'Your call',
          child: Material(
            color: palette.bar,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: isPhone
                  ? Row(
                      spacing: 8,
                      children: [
                        Expanded(child: about),
                        for (final button in buttons)
                          SizedBox(width: 72, child: button),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        about,
                        if (watch != null)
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

/// Whether the app has seen encryption work on everything in the call. The
/// full call signs need the real call keys.
class EncryptionSign extends StatelessWidget {
  const EncryptionSign({super.key, required this.state, required this.colour});

  final CallState state;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final senders = state.people.where((person) => !person.isOnlyListening);
    final isChecked =
        senders.isNotEmpty && senders.every((person) => person.isEncrypted);
    final isQuiet = state.people.isNotEmpty && senders.isEmpty;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(
          isChecked || isQuiet
              ? Icons.lock_outline
              : Icons.warning_amber_rounded,
          size: 16,
          color: colour,
        ),
        Flexible(
          child: Text(
            isChecked
                ? 'Encrypted with a test key'
                : isQuiet
                ? 'Nobody here may speak'
                : 'Checking encryption',
            style: TextStyle(fontSize: 14, color: colour),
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
      padding: const EdgeInsets.symmetric(vertical: 6),
      minimumSize: const Size(48, 52),
    ),
    onPressed: onTap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20),
        Text(
          text,
          semanticsLabel: label,
          maxLines: 1,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.normal),
        ),
      ],
    ),
  );
}
