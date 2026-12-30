import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../state/timeline.dart';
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
    final messenger = ScaffoldMessenger.of(context);
    final name = _channel.name;
    final timeline = widget.session.timelineOf(_channel);
    final before = timeline.pending.toSet();
    final sending = timeline.send(
      _words.text.trim(),
      files: [themeAttachment(widget.theme)],
    );
    final message = timeline.pending.firstWhere((m) => !before.contains(m));
    unawaited(sending.then((_) => _tell(messenger, timeline, message, name)));
    Navigator.pop(context);
  }

  static void _tell(
    ScaffoldMessengerState messenger,
    Timeline timeline,
    PendingMessage message,
    String channel,
  ) {
    if (!messenger.mounted) return;
    final text = switch (message.problem) {
      final problem? => 'The theme was not posted in #$channel. $problem',
      _ when timeline.pending.contains(message) =>
        'The theme is posted in #$channel once the connection is back.',
      _ => 'The theme is posted in #$channel.',
    };
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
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
