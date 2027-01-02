import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/outgoing_file.dart';
import '../state/session.dart';
import '../theme/look.dart';
import 'theme_attachment.dart';

/// The channels where the person may post a file, on the server on screen.
List<Channel> channelsForThemes(Session session) =>
    channelsForFiles(session.server);

/// The channels of [server] where the person may post a file.
List<Channel> channelsForFiles(ServerDetails? server) => [
  if (server != null && server.maxFileBytes != null)
    for (final channel in server.channels)
      if (channel.kind == ChannelKind.text &&
          channel.may('send_messages') &&
          channel.may('attach_files'))
        channel,
];

/// Posts [words], [file] or both in [channel], and says how that went. [what] is what it is called.
void postInChannel(
  ScaffoldMessengerState messenger,
  Session session,
  Channel channel,
  OutgoingFile? file, {
  required String what,
  String words = '',
}) {
  final timeline = session.timelineOf(channel);
  final before = timeline.pending.toSet();
  final sending = timeline.send(words, files: [?file]);
  final message = timeline.pending.firstWhere((m) => !before.contains(m));
  final name = channel.name;
  unawaited(
    sending.then((_) {
      if (!messenger.mounted) return;
      final text = switch (message.problem) {
        final problem? => '$what was not posted in #$name. $problem',
        _ when timeline.pending.contains(message) =>
          '$what is posted in #$name once the connection is back.',
        _ => '$what is posted in #$name.',
      };
      messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text)));
    }),
  );
}

/// Asks for a channel, and posts [theme] there.
class ShareThemeDialog extends StatefulWidget {
  const ShareThemeDialog({
    super.key,
    required this.session,
    required this.theme,
    required this.channels,
  });

  final Session session;
  final Look theme;

  /// Not empty.
  final List<Channel> channels;

  @override
  State<ShareThemeDialog> createState() => _ShareThemeDialogState();
}

class _ShareThemeDialogState extends State<ShareThemeDialog> {
  late Channel _channel = widget.channels.firstWhere(
    (channel) => channel.id == widget.session.channel?.id,
    orElse: () => widget.channels.first,
  );
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _send() {
    postInChannel(
      ScaffoldMessenger.of(context),
      widget.session,
      _channel,
      themeAttachment(widget.theme),
      what: 'The theme',
      words: _words.text.trim(),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Post ${widget.theme.name}'),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          DropdownButtonFormField<Channel>(
            initialValue: _channel,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Channel'),
            items: [
              for (final channel in widget.channels)
                DropdownMenuItem(
                  value: channel,
                  child: Text(
                    '#${channel.name}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (channel) => _channel = channel!,
          ),
          TextField(
            controller: _words,
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Message',
              hintText: 'Not needed',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _send, child: const Text('Post')),
    ],
  );
}
