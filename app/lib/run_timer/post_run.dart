import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../state/session.dart';
import '../theme_sharing/share_theme_dialog.dart' show postInChannel;

/// The text channels where the person may write, on the server on screen.
List<Channel> channelsForRuns(Session session) => [
  for (final channel in session.server?.channels ?? const <Channel>[])
    if (channel.kind == ChannelKind.text && channel.may('send_messages'))
      channel,
];

/// Asks for a channel, and posts [message] about a run there.
class PostRunDialog extends StatefulWidget {
  const PostRunDialog({
    super.key,
    required this.session,
    required this.message,
    required this.channels,
  });

  final Session session;
  final String message;

  /// Not empty.
  final List<Channel> channels;

  @override
  State<PostRunDialog> createState() => _PostRunDialogState();
}

class _PostRunDialogState extends State<PostRunDialog> {
  late Channel _channel = widget.channels.first;

  void _post() {
    postInChannel(
      ScaffoldMessenger.of(context),
      widget.session,
      _channel,
      null,
      what: 'The run',
      words: widget.message,
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Post your run'),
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
                    '# ${channel.name}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (channel) => setState(() => _channel = channel!),
          ),
          Text(widget.message, maxLines: 12, overflow: TextOverflow.ellipsis),
          const Muted('Null9 checks no run, so it is your word.'),
        ],
      ),
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _post, child: const Text('Post it')),
    ],
  );
}
