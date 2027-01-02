import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import 'server_clock.dart';
import 'shared_video.dart';

/// The video that this device watches together with others. It plays nothing itself: it knows
/// where everyone should be, and passes on who plays, pauses and skips.
class WatchTogether extends ChangeNotifier {
  WatchTogether(
    this._api, {
    required this._send,
    DateTime Function() time = DateTime.now,
  }) {
    _clock = ServerClock(
      ask: (number) => _send({'type': 'video_clock', 'sent': number}),
      onSet: notifyListeners,
      time: time,
    );
  }

  final Null9Api _api;
  final void Function(Json message) _send;
  late final ServerClock _clock;
  bool _isDisposed = false;

  /// The id of the video that this device watches, or asked to watch.
  String? get watchedId => _watchedId;
  String? _watchedId;

  /// How it is now. Null until the server has said so.
  SharedVideo? get video => _video;
  SharedVideo? _video;

  /// What was done to it last while this device watched.
  VideoChange? get lastChange => _lastChange;
  VideoChange? _lastChange;

  /// The video that ended for this device, and why.
  ({String id, VideoEnd why})? get ended => _ended;
  ({String id, VideoEnd why})? _ended;

  /// Whether the person agreed that YouTube may be contacted, which holds until the app ends.
  bool get mayLoadYoutube => _mayLoadYoutube;
  bool _mayLoadYoutube = false;

  void allowYoutube() {
    _mayLoadYoutube = true;
    notifyListeners();
  }

  bool get isChanging => _isChanging;
  bool _isChanging = false;

  /// Where everyone should be now. Null while that isn't known.
  Duration? get position => switch (_video) {
    null => null,
    final video when !video.isPlaying => video.position,
    final video => switch (_clock.now) {
      final now? => video.positionAt(now),
      null => null,
    },
  };

  void watch(String id) {
    _forget();
    _watchedId = id;
    _ended = null;
    _ask();
    notifyListeners();
  }

  void _ask() {
    _send({'type': 'video_watch', 'video_id': _watchedId});
    _clock.start();
  }

  void leave(String id) {
    if (_watchedId != id) return;
    _send({'type': 'video_leave', 'video_id': id});
    _forget();
    notifyListeners();
  }

  void _forget() {
    _clock.stop();
    _watchedId = null;
    _video = null;
    _lastChange = null;
  }

  /// The connection is new, and the server has forgotten who watches.
  void reconnected() {
    if (_watchedId != null) _ask();
  }

  void onNews(LiveVideoNews news) {
    switch (news) {
      case LiveVideo(:final video):
        _apply(video);
      case LiveVideoClosed(:final videoId, :final why):
        if (videoId != _watchedId) return;
        _forget();
        _ended = (id: videoId, why: why);
        notifyListeners();
      case LiveVideoClock(:final number, :final now):
        if (_watchedId != null) _clock.onAnswer(number, now);
    }
  }

  void _apply(SharedVideo video) {
    final before = _video;
    // An answer can come after newer news.
    final isOld = before != null && video.revision < before.revision;
    if (_isDisposed || video.id != _watchedId || isOld) return;
    if (before != null) {
      _lastChange = changeBetween(before, video) ?? _lastChange;
    }
    _video = video;
    notifyListeners();
  }

  /// Plays or pauses for everyone. Throws an [ApiException].
  Future<void> play() => _set(isPlaying: true);
  Future<void> pause() => _set(isPlaying: false);

  /// Skips for everyone, from where they are now. Throws an [ApiException].
  Future<void> skip(Duration by) => _set(by: by);

  Future<void> _set({bool? isPlaying, Duration by = Duration.zero}) async {
    final video = _video, now = position;
    if (video == null || now == null || _isChanging) return;
    final to = now + by;
    await _change(() async {
      try {
        _apply(
          await _api.setPlayback(
            video.id,
            revision: video.revision,
            isPlaying: isPlaying ?? video.isPlaying,
            position: to < Duration.zero
                ? Duration.zero
                : to > SharedVideo.latest
                ? SharedVideo.latest
                : to,
          ),
        );
      } on ApiException catch (error) {
        if (error.problem != ApiProblem.stale) rethrow;
        // Someone else was faster. Doing it again could undo what they did.
        _apply(await _api.video(video.id));
      }
    });
  }

  /// Whether those who watch may do the same. Only for the person who started it. Throws an
  /// [ApiException].
  Future<void> letViewersControl(bool mayThey) async {
    final video = _video;
    if (video == null || _isChanging) return;
    // The server tells everyone who watches, this device too.
    await _change(() => _api.letViewersControl(video.id, mayThey: mayThey));
  }

  Future<void> _change(Future<void> Function() change) async {
    _isChanging = true;
    notifyListeners();
    try {
      await change();
    } finally {
      _isChanging = false;
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _clock.stop();
    _isDisposed = true;
    super.dispose();
  }
}
