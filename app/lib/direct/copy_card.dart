import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../keep_light/waiting.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';

/// Asks whether a new device gets the older messages, and says how far that is.
class CopyCard extends StatelessWidget {
  const CopyCard({super.key, required this.direct, required this.copy});

  final DirectMessages direct;
  final DirectCopy copy;

  @override
  Widget build(BuildContext context) {
    final name = '“${copy.name}”';
    Widget close(String text) => OutlinedButton(
      onPressed: () =>
          unawaited(tryDirect(context, () => direct.closeCopy(copy))),
      child: Text(text),
    );
    Widget copyThem(String text) => FilledButton(
      onPressed: () => unawaited(startCopy(context, direct, copy.sessionId)),
      child: Text(text),
    );
    Widget progress(String what) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: WaitingBar(
        value: copy.part,
        semanticsLabel: what,
        semanticsValue: switch (copy.part) {
          final part? => '${(part * 100).floor()}%',
          null => null,
        },
      ),
    );
    return switch (copy.state) {
      DirectCopyState.offered => DirectCard(
        icon: Icons.description_outlined,
        title: 'Copy your messages to $name?',
        text:
            "They go over sealed, and the server can't read them. Without this, "
            '$name shows only what comes from now on.',
        actions: [close('Not now'), copyThem('Copy them')],
      ),
      DirectCopyState.sending => DirectCard(
        icon: Icons.description_outlined,
        title: 'Copying your messages to $name',
        text: 'Keep Null9 open until this is done.',
        isRead: false,
        content: progress('Copying your messages'),
      ),
      DirectCopyState.sent => DirectCard(
        icon: Icons.check,
        title: 'Your messages are ready for $name',
        text:
            'It loads them by itself when Null9 is open there. They wait for 7 '
            'days.',
        actions: [close('OK')],
      ),
      DirectCopyState.receiving => DirectCard(
        icon: Icons.description_outlined,
        title: 'Loading your older messages',
        text: 'They come from $name.',
        isRead: false,
        content: progress('Loading your older messages'),
      ),
      DirectCopyState.received => DirectCard(
        icon: Icons.check,
        title: 'Your older messages are here',
        text: switch (copy.messages) {
          1 => 'One message came from $name.',
          final count => '$count messages came from $name.',
        },
        actions: [close('OK')],
      ),
      DirectCopyState.failed => DirectCard(
        icon: Icons.warning_amber_rounded,
        isWarning: true,
        title: 'Your older messages could not be copied',
        text: '${copy.problem} Nothing on this device changed.',
        actions: [close('OK')],
      ),
    };
  }
}

/// Copies the messages to the device with [sessionId], and says so if that failed.
Future<void> startCopy(
  BuildContext context,
  DirectMessages direct,
  String sessionId,
) => tryDirect(context, () async {
  final device = direct.ownDevices
      .where((one) => one.sessionId == sessionId)
      .firstOrNull;
  if (device != null) await direct.copyTo(device);
});
