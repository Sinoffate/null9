import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'shared_video.dart';
import 'watch_together.dart';

/// A moment of a video, such as 1:05 or 2:01:05.
String videoTime(Duration at) {
  String two(int number) => '${number % 60}'.padLeft(2, '0');
  return at.inHours > 0
      ? '${at.inHours}:${two(at.inMinutes)}:${two(at.inSeconds)}'
      : '${at.inMinutes}:${two(at.inSeconds)}';
}

/// What someone did last, such as "Ann paused". Null if nobody did anything yet.
String? changeInWords(Session session, WatchTogether videos) {
  final by = videos.video?.changedBy;
  final what = switch (videos.lastChange) {
    null => null,
    VideoChange.played => 'pressed play',
    VideoChange.paused => 'paused',
    VideoChange.skipped => 'skipped to ${videoTime(videos.video!.position)}',
  };
  if (what == null) return null;
  return by == session.account.id
      ? 'You $what'
      : '${by == null ? 'Someone' : session.nameOf(by)} $what';
}

/// Plays, pauses and skips for everyone who watches. It stands below the picture, never in
/// front of it, because YouTube forbids that.
class VideoControls extends StatefulWidget {
  const VideoControls({super.key, required this.session, this.onEnd});

  final Session session;

  /// Ends the video for everyone. Null for people who may not.
  final VoidCallback? onEnd;

  @override
  State<VideoControls> createState() => _VideoControlsState();
}

class _VideoControlsState extends State<VideoControls> {
  static const _step = Duration(seconds: 10);

  Session get _session => widget.session;
  WatchTogether get _videos => _session.videos;

  /// Has the time go on.
  late final Timer _clock;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_videos.video?.isPlaying ?? false) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _attempt(Future<void> Function() action) async {
    setState(() => _problem = null);
    try {
      await action();
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _videos,
    builder: (context, _) {
      final video = _videos.video;
      if (video == null) return const SizedBox.shrink();
      final palette = context.palette;
      final muted = TextStyle(fontSize: 14, color: palette.muted);
      final isMine = video.startedBy == _session.account.id;
      final mayControl = isMine || video.viewersControl;
      final position = _videos.position;
      VoidCallback? can(Future<void> Function() action) =>
          mayControl && position != null && !_videos.isChanging
          ? () => _attempt(action)
          : null;
      final names = [
        for (final id in video.viewers)
          id == _session.account.id ? 'You' : _session.nameOf(id),
      ]..sort((a, b) => a == 'You' ? -1 : (b == 'You' ? 1 : a.compareTo(b)));
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Back 10 seconds for everyone',
                  onPressed: can(() => _videos.skip(-_step)),
                  icon: const Icon(Icons.replay_10),
                ),
                IconButton.filled(
                  tooltip: video.isPlaying
                      ? 'Pause for everyone'
                      : 'Play for everyone',
                  onPressed: can(
                    video.isPlaying ? _videos.pause : _videos.play,
                  ),
                  icon: Icon(video.isPlaying ? Icons.pause : Icons.play_arrow),
                ),
                IconButton(
                  tooltip: 'Ahead 10 seconds for everyone',
                  onPressed: can(() => _videos.skip(_step)),
                  icon: const Icon(Icons.forward_10),
                ),
                Text(
                  position == null ? '…' : videoTime(position),
                  style: const TextStyle(
                    fontSize: 16,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                if (isMine)
                  FilterChip(
                    label: const Text('Viewers can pause and skip'),
                    selected: video.viewersControl,
                    onSelected: _videos.isChanging
                        ? null
                        : (may) =>
                              _attempt(() => _videos.letViewersControl(may)),
                  ),
                if (widget.onEnd case final onEnd?)
                  OutlinedButton(
                    onPressed: onEnd,
                    child: const Text('End the video'),
                  ),
              ],
            ),
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                _problem ??
                    changeInWords(_session, _videos) ??
                    (video.isPlaying ? 'Playing' : 'Paused'),
                style: _problem == null
                    ? muted
                    : muted.copyWith(color: palette.danger),
              ),
            ),
            if (!mayControl)
              Text(
                'Only ${video.startedBy == null ? 'the person who started it' : _session.nameOf(video.startedBy!)} can pause and skip.',
                style: muted,
              ),
            Text(
              'Watching: ${names.join(', ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
          ],
        ),
      );
    },
  );
}
