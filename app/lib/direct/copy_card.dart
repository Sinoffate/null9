import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_list.dart' show sizeText;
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
      child: LinearProgressIndicator(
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
      DirectCopyState.sendingFiles => DirectCard(
        icon: Icons.description_outlined,
        title: 'Copying your files to $name',
        text: copy.isWaiting
            ? 'The rest waits for space on the server. Open Null9 on $name, so '
                  'that it takes what is there.'
            : 'Your messages are ready there. If you close Null9, this goes on '
                  'the next time.',
        isRead: false,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            progress('Copying your files'),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${copy.filesDone} of ${copy.files} files'),
            ),
          ],
        ),
        actions: [close('Stop')],
      ),
      DirectCopyState.sent => DirectCard(
        icon: Icons.check,
        title: copy.files == 0
            ? 'Your messages are ready for $name'
            : 'Your messages and files are ready for $name',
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
        title: copy.messages > 0
            ? 'Your older messages are here'
            : 'Files of your older messages are here',
        text: switch ((copy.messages, copy.files)) {
          (1, 0) => 'One message came from $name.',
          (final count, 0) => '$count messages came from $name.',
          (0, final files) => '${_files(files)} came from $name.',
          (1, final files) =>
            'One message and ${_files(files)} came from $name.',
          (final count, final files) =>
            '$count messages and ${_files(files)} came from $name.',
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
      DirectCopyState.filesFailed => DirectCard(
        icon: Icons.warning_amber_rounded,
        isWarning: true,
        title: 'Some of your files could not be copied',
        text: copy.problem,
        actions: [close('OK')],
      ),
    };
  }
}

String _files(int count) => count == 1 ? 'one file' : '$count files';

/// Asks whether the files go along. Null if the person thought better of it.
Future<bool?> _askAboutFiles(
  BuildContext context,
  ({int files, int size}) here,
) => showDialog(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Copy your files too?'),
    content: Text(
      'Your messages have ${_files(here.files)} on this device, '
      '${sizeText(here.size)} in all. They go through the server sealed, and it '
      "can't open them.",
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Only messages'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Messages and files'),
      ),
    ],
  ),
);

/// Copies the messages to the device with [sessionId], and their files if the person wants
/// that. Says so if it failed.
Future<void> startCopy(
  BuildContext context,
  DirectMessages direct,
  String sessionId,
) => tryDirect(context, () async {
  final device = direct.ownDevices
      .where((one) => one.sessionId == sessionId)
      .firstOrNull;
  if (device == null) return;
  final here = await direct.filesToCopy();
  var withFiles = false;
  if (here.files > 0) {
    if (!context.mounted) return;
    final answer = await _askAboutFiles(context, here);
    if (answer == null) return;
    withFiles = answer;
  }
  await direct.copyTo(device, withFiles: withFiles);
});
