import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/streams_view.dart' show channelsToStreamIn;
import '../state/session.dart';
import '../theme/palette.dart';
import 'video_controls.dart' show videoTime;
import 'youtube_link.dart';

/// The voice channels of the server on screen in which this person may start a video.
List<Channel> channelsForVideos(Session session) => [
  for (final channel in channelsToStreamIn(session))
    if (session.hasVideos(channel.id) && mayStartVideoIn(channel)) channel,
];

/// Whether someone who may stream in [channel] may also start a video there. It has sound.
bool mayStartVideoIn(Channel channel) =>
    channel.may('connect') &&
    channel.may('share_screen') &&
    channel.may('start_streams') &&
    channel.may('speak') &&
    channel.may('share_sound') &&
    !channel.isTakenOut;

/// Asks which video to watch together, and where. Answers with it once it has begun.
Future<Message?> showStartVideo(
  BuildContext context,
  Session session, {
  required List<Channel> channels,
  Channel? first,
}) => showDialog<Message>(
  context: context,
  builder: (_) => _StartVideo(
    session: session,
    channels: channels,
    first: channels.contains(first) ? first! : channels.first,
  ),
);

class _StartVideo extends StatefulWidget {
  const _StartVideo({
    required this.session,
    required this.channels,
    required this.first,
  });

  final Session session;
  final List<Channel> channels;
  final Channel first;

  @override
  State<_StartVideo> createState() => _StartVideoState();
}

class _StartVideoState extends State<_StartVideo> {
  final _link = TextEditingController();
  final _title = TextEditingController();
  late Channel _channel = widget.first;
  bool _viewersControl = true;
  bool _isBusy = false;
  String? _problem;

  YoutubeVideo? get _video => readYoutubeLink(_link.text);

  @override
  void dispose() {
    _link.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final video = _video;
    if (video == null || _isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final made = await widget.session.startVideo(
        _channel,
        title: _title.text.trim(),
        youtubeId: video.id,
        position: video.start,
        viewersControl: _viewersControl,
      );
      if (mounted) Navigator.pop(context, made);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final isWrong = _link.text.trim().isNotEmpty && video == null;
    return AlertDialog(
      title: const Text('Watch a video together'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            TextField(
              controller: _link,
              autofocus: true,
              autocorrect: false,
              keyboardType: TextInputType.url,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _start(),
              decoration: InputDecoration(
                labelText: 'Link to a video on YouTube',
                errorText: isWrong
                    ? 'That is no link to a YouTube video'
                    : null,
                helperText: video == null || video.start == Duration.zero
                    ? 'It starts paused, so that nobody misses the beginning.'
                    : 'It starts paused, at ${videoTime(video.start)}.',
                helperMaxLines: 3,
              ),
            ),
            TextField(
              controller: _title,
              maxLength: 100,
              decoration: InputDecoration(
                labelText: 'Title (optional)',
                helperText:
                    'Everyone who can see ${_channel.name} sees the title and the '
                    'chat. The server and everyone who watches know which video '
                    'it is.',
                helperMaxLines: 5,
              ),
            ),
            if (widget.channels.length > 1)
              DropdownButtonFormField<Channel>(
                initialValue: _channel,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Voice channel'),
                items: [
                  for (final one in widget.channels)
                    DropdownMenuItem(
                      value: one,
                      child: Text(one.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (one) => setState(() => _channel = one!),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Viewers can pause and skip'),
              value: _viewersControl,
              onChanged: (may) => setState(() => _viewersControl = may),
            ),
            if (_problem case final problem?)
              Semantics(
                liveRegion: true,
                child: Text(
                  problem,
                  style: TextStyle(color: context.palette.danger),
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
        FilledButton(
          onPressed: video == null || _isBusy ? null : _start,
          child: const Text('Start the video'),
        ),
      ],
    );
  }
}
