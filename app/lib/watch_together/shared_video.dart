import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Whether [id] has the form of a video's id at YouTube. It goes into an address, so nothing
/// else may get that far.
bool isYoutubeId(String id) => _youtubeId.hasMatch(id);
final _youtubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// A video that people watch together, as the server last said it. Each app plays its own copy
/// and follows this. See `docs/watch-together.md`.
@immutable
class SharedVideo {
  const SharedVideo({
    required this.id,
    required this.youtubeId,
    required this.position,
    required this.movedAt,
    this.startedBy,
    this.changedBy,
    this.viewersControl = true,
    this.isPlaying = false,
    this.revision = 1,
    this.viewers = const [],
  });

  /// The last moment that the server takes.
  static const latest = Duration(hours: 24);

  /// Null if it is not as it should be. The server checks the same, but a wrong value here
  /// would end up in an address or move the player anywhere.
  static SharedVideo? read(Object? json) {
    if (json
        case {
          'video_id': final String id,
          'youtube_id': final String youtubeId,
          'started_by': final String? startedBy,
          'changed_by': final String? changedBy,
          'viewers_control': final bool viewersControl,
          'playing': final bool isPlaying,
          'position_ms': final int position,
          'moved_at': final int movedAt,
          'revision': final int revision,
          'viewers': final List<Object?> viewers,
        }
        when isYoutubeId(youtubeId) &&
            position >= 0 &&
            position <= latest.inMilliseconds &&
            movedAt >= 0 &&
            movedAt <= _latestTime) {
      return SharedVideo(
        id: id,
        youtubeId: youtubeId,
        startedBy: startedBy,
        changedBy: changedBy,
        viewersControl: viewersControl,
        isPlaying: isPlaying,
        position: Duration(milliseconds: position),
        movedAt: DateTime.fromMillisecondsSinceEpoch(movedAt, isUtc: true),
        revision: revision,
        viewers: viewers.whereType<String>().toList(),
      );
    }
    return null;
  }

  /// What a [DateTime] can hold.
  static const _latestTime = 8640000000000000;

  /// The id of the message that its chat hangs from.
  final String id;
  final String youtubeId;

  /// Null once that person has deleted their account.
  final String? startedBy;

  /// Who last played, paused or skipped.
  final String? changedBy;

  /// Whether everyone who watches can do that.
  final bool viewersControl;
  final bool isPlaying;

  /// Where it was at [movedAt] on the server's clock.
  final Duration position;
  final DateTime movedAt;

  /// Grows with each change.
  final int revision;
  final List<String> viewers;

  /// Where it is at [time] on the server's clock.
  Duration positionAt(DateTime time) {
    if (!isPlaying) return position;
    final now = position + time.difference(movedAt);
    return now < position
        ? position
        : now > latest
        ? latest
        : now;
  }
}

/// What someone did to a video that others watch too.
enum VideoChange { played, paused, skipped }

/// How [after] came from [before]. Null if only the viewers or who may control it changed.
VideoChange? changeBetween(SharedVideo before, SharedVideo after) {
  if (before.movedAt == after.movedAt &&
      before.position == after.position &&
      before.isPlaying == after.isPlaying) {
    return null;
  }
  if (before.isPlaying == after.isPlaying) return VideoChange.skipped;
  return after.isPlaying ? VideoChange.played : VideoChange.paused;
}

/// Why this device doesn't watch a video any more.
enum VideoEnd {
  over,
  notAllowed,
  tryAgain;

  static VideoEnd named(Object? name) => switch (name) {
    'over' => over,
    'not_allowed' => notAllowed,
    _ => tryAgain,
  };
}

/// What the server calls a video from YouTube in [Message.videoFrom].
const fromYoutube = 'youtube';
