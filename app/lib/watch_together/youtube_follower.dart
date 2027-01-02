import 'package:flutter/foundation.dart';

/// Where a video should be now.
typedef Wanted = ({
  String youtubeId,
  bool isPlaying,
  Duration position,

  /// Grows each time that someone plays, pauses or skips.
  int revision,
});

/// What YouTube's player does. The numbers are YouTube's.
enum PlayerState {
  notStarted(-1),
  ended(0),
  playing(1),
  paused(2),
  loading(3),
  waiting(5);

  const PlayerState(this.number);
  final int number;
}

/// What the page with YouTube's player says.
sealed class PlayerNews {
  const PlayerNews();

  /// Null for anything that the page never says. Scripts of YouTube run in it too.
  static PlayerNews? read(Object? text) {
    if (text is! String || text.length > 60) return null;
    if (text == 'ready') return const PlayerReady();
    if (text == 'blocked') return const PlayerBlocked();
    if (text == 'offline') return const PlayerProblem(null);
    if (_error.firstMatch(text) case final match?) {
      return PlayerProblem(int.parse(match[1]!));
    }
    if (_at.firstMatch(text) case final match?) {
      final number = int.parse(match[1]!);
      for (final state in PlayerState.values) {
        if (state.number == number) {
          return PlayerAt(state, _seconds(match[2]!), _seconds(match[3]!));
        }
      }
    }
    return null;
  }

  static final _error = RegExp(r'^error (\d{1,4})$');
  static final _at = RegExp(r'^at (-?\d) (\d{1,6}\.\d\d) (\d{1,6}\.\d\d)$');

  static Duration _seconds(String text) =>
      Duration(milliseconds: (double.parse(text) * 1000).round());
}

/// The player can take orders.
class PlayerReady extends PlayerNews {
  const PlayerReady();
}

/// The system lets it start only after a press in the picture.
class PlayerBlocked extends PlayerNews {
  const PlayerBlocked();
}

/// It can't play. [code] is YouTube's, or null if YouTube could not be reached.
class PlayerProblem extends PlayerNews {
  const PlayerProblem(this.code);
  final int? code;

  String get words => switch (code) {
    null => "YouTube can't be reached.",
    100 => 'This video is gone, or private.',
    101 || 150 => "YouTube doesn't let this video play here.",
    _ => "YouTube can't play this video here.",
  };
}

/// What it does, twice a second. [length] is zero until it knows it.
class PlayerAt extends PlayerNews {
  const PlayerAt(this.state, this.position, this.length);
  final PlayerState state;
  final Duration position;
  final Duration length;
}

/// Keeps YouTube's player at the moment where everyone is. It says what to do as the page's
/// `command` takes it.
///
/// A press on pause in the picture itself counts only here, until [goOn] or a press on play.
class YoutubeFollower extends ChangeNotifier {
  YoutubeFollower({
    required this._where,
    required this._say,
    this._time = DateTime.now,
  });

  final Wanted? Function() _where;
  final void Function(String command) _say;
  final DateTime Function() _time;

  /// Further off than this, the player jumps. It can't play a little faster.
  static const _mostOff = Duration(seconds: 1);
  static const _shortWait = Duration(seconds: 2);
  static const _longestWait = Duration(seconds: 32);

  bool _isReady = false;
  PlayerAt? _now;

  /// Which video the player has, and what the last change was that it followed.
  String? _loaded;
  int? _revision;

  /// Where it waits, if it has not started.
  Duration? _cuedAt;

  /// Until when what it was told may still be happening.
  DateTime? _busyUntil;

  /// Grows while jumping doesn't help, such as on a slow line or during an advertisement.
  Duration _patience = _shortWait;

  /// Whether it has played since it was last told to, and whether it is told to now.
  bool _hasPlayed = false;
  bool _isToldToPlay = false;
  DateTime? _toldAt;
  int _pausedReports = 0;

  /// What can't be helped, in words.
  PlayerProblem? get problem => _problem;
  PlayerProblem? _problem;

  /// Whether the person paused in the picture, so only for themselves.
  bool get isPausedHere => _isPausedHere;
  bool _isPausedHere = false;

  /// Whether the player seems to wait for a press in the picture.
  bool get needsPress => _needsPress;
  bool _needsPress = false;

  /// Whether the player can be seen. It may not play otherwise.
  set isSeen(bool isSeen) {
    if (_isSeen == isSeen) return;
    _isSeen = isSeen;
    check();
  }

  bool _isSeen = false;

  /// The page is new and knows nothing.
  void restart() {
    _isReady = false;
    _now = null;
    _loaded = null;
    _problem = null;
    _set(isPausedHere: false, needsPress: false);
  }

  void onMessage(Object? text) {
    switch (PlayerNews.read(text)) {
      case null:
        return;
      case PlayerReady():
        _isReady = true;
      case PlayerBlocked():
        _set(needsPress: true);
      case final PlayerProblem news:
        _problem = news;
        notifyListeners();
      case final PlayerAt news:
        _now = news;
        _pausedReports = news.state == PlayerState.paused
            ? _pausedReports + 1
            : 0;
        if (news.state == PlayerState.playing && _isToldToPlay) {
          _hasPlayed = true;
          _set(isPausedHere: false, needsPress: false);
        }
    }
    check();
  }

  /// Back to where the others are, after the person paused in the picture.
  void goOn() {
    _set(isPausedHere: false);
    _play();
  }

  /// Compares the player with where it should be, and says what to do.
  void check() {
    final want = _where();
    if (!_isReady || want == null || _problem != null) return;
    final state = _now?.state;
    final isMoving =
        state == PlayerState.playing || state == PlayerState.loading;
    if (!_isSeen) {
      if (_isToldToPlay || (isMoving && !_isBusy)) _pause();
      return;
    }
    if (_loaded != want.youtubeId) return _load(want);
    if (_revision != want.revision) {
      _revision = want.revision;
      _busyUntil = null;
      _patience = _shortWait;
    }
    want.isPlaying ? _followPlaying(want) : _followPaused(want, isMoving);
  }

  void _followPlaying(Wanted want) {
    if (_isPausedHere) return;
    if (!_isToldToPlay) return _play();
    final now = _now;
    switch (now?.state) {
      case null || PlayerState.loading:
        return;
      case PlayerState.playing:
        if ((want.position - now!.position).abs() <= _mostOff) {
          _patience = _shortWait;
        } else if (!_isBusy && !_isPast(want, now)) {
          _seek(want.position);
          _wait(_patience);
          _patience *= 2;
          if (_patience > _longestWait) _patience = _longestWait;
        }
      case PlayerState.ended:
        // Someone may have skipped back.
        if (!_isBusy && !_isPast(want, now!)) _load(want);
      case PlayerState.paused when _hasPlayed:
        // Jumping can look like a short pause.
        if (!_isBusy && _pausedReports > 1) _set(isPausedHere: true);
      case PlayerState.paused || PlayerState.notStarted || PlayerState.waiting:
        if (_time().difference(_toldAt!) > const Duration(seconds: 6)) {
          _set(needsPress: true);
        }
    }
  }

  void _followPaused(Wanted want, bool isMoving) {
    _set(isPausedHere: false, needsPress: false);
    final now = _now;
    if (_isToldToPlay || (isMoving && !_isBusy)) return _pause();
    if (_isBusy || now == null || _isPast(want, now)) return;
    switch (now.state) {
      case PlayerState.paused:
        if ((want.position - now.position).abs() >
            const Duration(milliseconds: 300)) {
          _seek(want.position);
          _wait(_patience);
          _patience *= 2;
          if (_patience > _longestWait) _patience = _longestWait;
        }
      case PlayerState.notStarted || PlayerState.waiting || PlayerState.ended:
        // Jumping would start it.
        if (_cuedAt != want.position) _load(want);
      case PlayerState.playing || PlayerState.loading:
        return;
    }
  }

  /// Whether everyone is at the end, where there is nothing to jump to.
  static bool _isPast(Wanted want, PlayerAt now) =>
      now.length > Duration.zero &&
      want.position > now.length - const Duration(seconds: 1);

  bool get _isBusy => switch (_busyUntil) {
    null => false,
    final until => _time().isBefore(until),
  };

  void _wait(Duration time) => _busyUntil = _time().add(time);

  void _load(Wanted want) {
    _loaded = want.youtubeId;
    _revision = want.revision;
    _cuedAt = want.isPlaying ? null : want.position;
    _say(
      '${want.isPlaying ? 'load' : 'cue'} ${want.youtubeId} '
      '${_inSeconds(want.position)}',
    );
    _startsNow(want.isPlaying);
    _wait(_shortWait);
    _set(isPausedHere: false, needsPress: false);
  }

  void _play() {
    _say('play');
    _startsNow(true);
    _busyUntil = null;
  }

  void _pause() {
    _say('pause');
    _startsNow(false);
    _wait(const Duration(milliseconds: 700));
  }

  void _seek(Duration to) => _say('seek ${_inSeconds(to)}');

  void _startsNow(bool isPlaying) {
    _isToldToPlay = isPlaying;
    _toldAt = _time();
    _hasPlayed = false;
    _pausedReports = 0;
  }

  void _set({bool? isPausedHere, bool? needsPress}) {
    final was = (_isPausedHere, _needsPress);
    _isPausedHere = isPausedHere ?? _isPausedHere;
    _needsPress = needsPress ?? _needsPress;
    if (was != (_isPausedHere, _needsPress)) notifyListeners();
  }

  static String _inSeconds(Duration time) =>
      (time.inMilliseconds / 1000).toStringAsFixed(2);
}
