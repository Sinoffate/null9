import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:screenshot/screenshot.dart';

import '../api/models.dart';
import '../files/file_list.dart';
import '../files/file_saver.dart';
import '../files/outgoing_file.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart' hide Mark;
import '../screens/timeline_view.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../theme_sharing/share_theme_dialog.dart';
import 'drawing.dart';
import 'mark_up.dart';

/// What the window of a screenshot opens with.
sealed class ScreenshotState {
  const ScreenshotState();
}

/// There is a picture.
class ScreenshotPicture extends ScreenshotState {
  const ScreenshotPicture(this.pixels);

  final Pixels pixels;
}

/// There is none, for a reason that the person can do something about.
class ScreenshotProblem extends ScreenshotState {
  const ScreenshotProblem(this.text, {this.mayTryAgain = true});

  final String text;
  final bool mayTryAgain;
}

/// Why nothing can be sent to [channel] of [server] now. Null if it can.
String? whyNotSend(ServerDetails? server, Channel? channel) => switch ((
  server,
  channel,
)) {
  (null, _) => 'No server is open in Null9. You can still save the picture.',
  (final server?, _) when server.maxFileBytes == null =>
    '${server.name} takes no files. You can still save the picture.',
  (_, final channel?) when channel.kind == ChannelKind.text =>
    !channel.may('send_messages')
        ? 'You may not write in #${channel.name}. Pick another channel, or save '
              'the picture.'
        : !channel.may('attach_files')
        ? 'You may not send files in #${channel.name}. Pick another channel, or '
              'save the picture.'
        : null,
  (final server?, _) =>
    channelsForFiles(server).isEmpty
        ? '${server.name} has no channel where you may send files. You can still '
              'save the picture.'
        : 'No text channel is open. Pick one to send the picture to.',
};

/// The window of one screenshot: draw on it, then send it or save it.
class ScreenshotWindow extends StatefulWidget {
  const ScreenshotWindow({
    super.key,
    required this.session,
    required this.picksChannel,
    required this.saver,
    required this.first,
    required this.onClosed,
    required this.onTryAgain,
  });

  final Session session;

  /// Whether it starts with the channel that is open.
  final bool picksChannel;
  final FileSaver saver;
  final ScreenshotState first;
  final VoidCallback onClosed;
  final VoidCallback onTryAgain;

  @override
  State<ScreenshotWindow> createState() => ScreenshotWindowState();
}

class ScreenshotWindowState extends State<ScreenshotWindow> {
  Session get _session => widget.session;

  late final Drawing? _drawing = switch (widget.first) {
    ScreenshotPicture(:final pixels) => Drawing(pixels),
    ScreenshotProblem() => null,
  };

  /// Whether the person still has to say what a black picture is.
  late bool _isBlack = _drawing?.pixels.isBlack ?? false;

  /// Where they were when they took it. What they open later changes nothing.
  late final String? _serverId;
  late String? _channelId;
  final _words = TextEditingController();

  /// Always the same one. Signing out ends the session a moment before this window closes,
  /// and nothing can listen to it anew by then.
  late final _changes = Listenable.merge([_session, _words]);
  bool _isBusy = false;
  bool _isAsking = false;

  /// Whether the message is on its way. It goes on without this window.
  bool _isSending = false;
  String? _problem;
  String? _news;

  /// How much was drawn when it was last saved. Then there is nothing to lose.
  List<Mark>? _saved;

  @override
  void initState() {
    super.initState();
    _serverId = _session.serverId;
    _channelId = switch (_session.channel) {
      final channel?
          when widget.picksChannel && channel.kind == ChannelKind.text =>
        channel.id,
      _ => null,
    };
  }

  @override
  void dispose() {
    _words.dispose();
    _drawing?.dispose();
    super.dispose();
  }

  ServerDetails? get _server => switch (_serverId) {
    final id? => _session.detailsOf(id),
    null => null,
  };

  Channel? get _channel => _server?.channels
      .where((channel) => channel.id == _channelId)
      .firstOrNull;

  /// Closes it, and asks first if something was drawn.
  Future<void> close() async {
    if (_isSending) return widget.onClosed();
    if (_isBusy || _isAsking) return;
    final drawing = _drawing;
    if (drawing != null && drawing.marks != _saved) {
      _isAsking = true;
      final mayClose = await mayDrop(context, drawing);
      _isAsking = false;
      if (!mounted || !mayClose) return;
    }
    widget.onClosed();
  }

  Future<void> _run(Future<void> Function(Uint8List picture) step) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = _news = null;
    });
    try {
      await step(await _drawing!.render());
    } on Object {
      _problem = 'The picture could not be made.';
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _save() => _run((picture) async {
    final marks = _drawing!.marks;
    try {
      final isSaved = await widget.saver.save(
        'Screenshot ${_timeOf(DateTime.now())}.png',
        (file) => file.writeAsBytes(picture),
      );
      if (!isSaved) return;
      _saved = marks;
      _news = 'The picture is saved.';
    } on FileSystemException {
      _problem = 'The picture could not be saved there.';
    }
  });

  static String _timeOf(DateTime time) => time
      .toIso8601String()
      .split('.')
      .first
      .replaceAll('T', ' ')
      .replaceAll(':', '.');

  Future<void> _send() => _run((picture) async {
    final (server, channel) = (_server, _channel);
    // Both can change while the picture is made.
    if (!mounted || whyNotSend(server, channel) != null) return;
    final most = server!.maxFileBytes!;
    if (picture.length > most) {
      _problem =
          'The picture has ${sizeText(picture.length)}, and ${server.name} takes '
          'files of up to ${sizeText(most)}. Take a smaller part, or save it.';
      return;
    }
    final timeline = _session.timelineOf(channel!);
    final before = timeline.pending.toSet();
    final words = _words.text.trim();
    final sending = timeline.send(
      _serverId == _session.serverId
          ? writeMentions(words, _session.members)
          : words,
      files: [
        OutgoingFile(
          name: 'screenshot.png',
          size: picture.length,
          open: () => Stream.value(picture),
        ),
      ],
    );
    final message = timeline.pending.firstWhere((m) => !before.contains(m));
    _isSending = true;
    await sending;
    _isSending = false;
    if (!mounted) return;
    if (message.problem case final problem?) {
      // It stays here, where the person can try again, and not in the channel as well.
      timeline.discard(message);
      _problem = 'The picture was not sent. $problem';
      return;
    }
    // Without a connection it waits in the channel, as every message does.
    widget.onClosed();
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: switch (widget.first) {
      ScreenshotProblem(:final text, :final mayTryAgain) => _note(
        title: 'There is no screenshot',
        text: text,
        actions: [
          OutlinedButton(
            onPressed: widget.onClosed,
            child: const Text('Close'),
          ),
          if (mayTryAgain)
            FilledButton(
              onPressed: widget.onTryAgain,
              child: const Text('Try again'),
            ),
        ],
      ),
      ScreenshotPicture() when _isBlack => _note(
        title: 'This picture is all black',
        text:
            'This game hides itself from screenshots. Try borderless window mode '
            'in the game.',
        actions: [
          OutlinedButton(
            onPressed: () => setState(() => _isBlack = false),
            child: const Text('Use it anyway'),
          ),
          FilledButton(
            onPressed: widget.onTryAgain,
            child: const Text('Try again'),
          ),
        ],
      ),
      ScreenshotPicture() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Expanded(
            // Nothing may change in what is being sent.
            child: AbsorbPointer(
              absorbing: _isBusy,
              child: MarkUp(drawing: _drawing!),
            ),
          ),
          ListenableBuilder(
            listenable: _changes,
            builder: (context, _) => _bottom(),
          ),
        ],
      ),
    },
  );

  Widget _note({
    required String title,
    required String text,
    required List<Widget> actions,
  }) => Center(
    child: SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            Text(text),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ),
      ),
    ),
  );

  Widget _bottom() {
    final (server, channel) = (_server, _channel);
    final channels = channelsForFiles(server);
    final whyNot = whyNotSend(server, channel);
    final over = tooLong(_words.text.trim());
    final isOff = _isBusy || whyNot != null || over > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (_problem case final problem?) Problem(problem),
        if (over > 0) Problem('$over characters too long to send.'),
        if (whyNot != null)
          Semantics(
            liveRegion: true,
            child: Text(whyNot, style: TextStyle(color: context.palette.muted)),
          ),
        if (_news case final news?)
          Semantics(liveRegion: true, child: Text(news)),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.end,
          children: [
            if (channels.isNotEmpty) _picker(server!, channel, channels),
            SizedBox(
              width: 260,
              child: TextField(
                controller: _words,
                enabled: !_isBusy,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Message',
                  hintText: 'Not needed',
                ),
              ),
            ),
            TextButton(
              onPressed: _isBusy ? null : () => unawaited(close()),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: _isBusy ? null : () => unawaited(_save()),
              child: const Text('Save as a file'),
            ),
            FilledButton(
              onPressed: isOff ? null : () => unawaited(_send()),
              child: Text(_isBusy ? 'One moment…' : 'Send'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _picker(
    ServerDetails server,
    Channel? channel,
    List<Channel> channels,
  ) => SizedBox(
    width: 320,
    child: DropdownButtonFormField<String>(
      // It keeps its own value otherwise, also of a channel that is gone.
      key: ValueKey(channels.any((one) => one.id == channel?.id)),
      initialValue: channels.any((one) => one.id == channel?.id)
          ? channel!.id
          : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: 'To a channel on ${server.name}'),
      hint: const Text('Pick a channel'),
      selectedItemBuilder: (_) => [
        for (final one in channels)
          Text(
            'To #${one.name} on ${server.name}',
            overflow: TextOverflow.ellipsis,
          ),
      ],
      items: [
        for (final one in channels)
          DropdownMenuItem(
            value: one.id,
            child: Text('#${one.name}', overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _isBusy ? null : (id) => setState(() => _channelId = id),
    ),
  );
}
