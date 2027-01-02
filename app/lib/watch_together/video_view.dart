import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../message_body/message_body.dart' show openInBrowser;
import '../permissions/models.dart';
import '../permissions/protection.dart';
import '../permissions/ranks.dart';
import '../screens/watching_view.dart' show PictureMessage;
import '../state/session.dart';
import '../theme/palette.dart';
import 'shared_video.dart';
import 'video_controls.dart';
import 'youtube_link.dart';
import 'youtube_player.dart';

/// Where the picture of a stream would be, for a video that people watch together.
class VideoView extends StatefulWidget {
  const VideoView({
    super.key,
    required this.session,
    required this.video,
    required this.onList,
  });

  final Session session;

  /// The message that its chat hangs from.
  final Message video;

  /// Leads to the list of all streams.
  final VoidCallback onList;

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  Session get _session => widget.session;
  Message get _message => widget.video;
  bool get _isMine => _message.authorId == _session.account.id;
  bool _isEnding = false;
  String? _problem;

  /// The server checks the same.
  bool get _mayEnd {
    if (_isMine) return true;
    final channel = _session.loadedChannel(_message.channelId);
    return channel != null &&
        channel.may('take_out_members') &&
        _session.mayAct(
          Act.move,
          _message.authorId,
          place: Place.channel(channel.id),
        );
  }

  Future<void> _end() async {
    setState(() {
      _isEnding = true;
      _problem = null;
    });
    try {
      await _session.streams.stop(_message);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isEnding = false);
  }

  Widget _endButton() => OutlinedButton(
    onPressed: _isEnding ? null : _end,
    child: const Text('End the video'),
  );

  Widget _say(String title, String text, [List<Widget> buttons = const []]) =>
      PictureMessage(
        icon: const Icon(Icons.ondemand_video, size: 40),
        title: title,
        text: _problem ?? text,
        colour: _problem == null ? null : context.palette.danger,
        buttons: buttons,
      );

  /// Null while this device watches.
  Widget? _notWatching() {
    final videos = _session.videos;
    final name = _message.authorName;
    final end = switch (videos.ended) {
      (:final id, :final why) when id == _message.id => why,
      _ => null,
    };
    if (_message.streamEndedAt != null || end == VideoEnd.over) {
      return _say(
        'The video is over',
        'The chat stays open. You can find it later under Ended streams.',
        [
          OutlinedButton(
            onPressed: widget.onList,
            child: const Text('Back to streams'),
          ),
        ],
      );
    }
    if (!_session.hasVideos(_message.channelId) ||
        _message.videoFrom != fromYoutube) {
      return _say(
        '${_isMine ? 'You' : name} started a video to watch together',
        "Here you can read the chat. This app can't show the video yet.",
      );
    }
    if (videos.watchedId == _message.id) return null;
    final channel = _session.loadedChannel(_message.channelId);
    final mayWatch =
        channel != null &&
        _session.mayWatchIn(channel) &&
        end != VideoEnd.notAllowed;
    return _say(
      '${_isMine ? 'You' : name} started a video to watch together',
      !mayWatch
          ? 'You may read the chat here, but not watch.'
          : end == VideoEnd.tryAgain
          ? "That didn't work. Try again in a moment."
          : 'Everyone sees the same moment of it.',
      [
        if (_mayEnd) _endButton(),
        if (mayWatch)
          FilledButton(
            onPressed: () => videos.watch(_message.id),
            child: const Text('Watch'),
          ),
      ],
    );
  }

  /// Nothing may come from YouTube before the person agreed.
  Widget _ask() => _say(
    'This video comes from YouTube',
    'YouTube sees your internet address and may show its own advertisements. Null9 asks '
        'again the next time it starts.',
    [
      FilledButton(
        onPressed: _session.videos.allowYoutube,
        child: const Text('Load YouTube'),
      ),
    ],
  );

  /// Where the player can't be here. [problem] says why, if that is known.
  Widget _inBrowser(SharedVideo video, String? problem) => _say(
    'Open the video in your browser',
    "${problem ?? "Null9 can't play it on this device."} YouTube opens where the others are "
        'now, and the controls below say when to pause or skip.',
    [
      FilledButton(
        onPressed: () => unawaited(
          openInBrowser(
            youtubePage(
              video.youtubeId,
              _session.videos.position ?? video.position,
            ),
          ),
        ),
        child: const Text('Open on YouTube'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.videos]),
    builder: (context, _) {
      if (_notWatching() case final message?) return message;
      final videos = _session.videos;
      final video = videos.video;
      if (video == null) {
        return _say('Waiting for the video…', '');
      }
      return LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: !videos.mayLoadYoutube
                  ? _ask()
                  : YoutubePlayer(
                      key: ValueKey(_message.id),
                      videos: videos,
                      onLink: (address) => unawaited(openInBrowser(address)),
                      instead: (problem) => _inBrowser(video, problem),
                    ),
            ),
            // In large text they can be higher than a phone has room for.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
              child: SingleChildScrollView(
                child: VideoControls(
                  session: _session,
                  onEnd: _mayEnd && !_isEnding ? _end : null,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
