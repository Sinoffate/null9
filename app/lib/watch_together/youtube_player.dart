import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'watch_together.dart';
import 'youtube_follower.dart';
import 'youtube_window.dart';

/// YouTube's own player, at the moment where everyone is.
///
/// YouTube allows nothing in front of it, and it may only play while it can be seen. So it
/// goes away and pauses while a menu or a window of the app is over it.
class YoutubePlayer extends StatefulWidget {
  const YoutubePlayer({
    super.key,
    required this.videos,
    required this.onLink,
    required this.instead,
  });

  final WatchTogether videos;
  final void Function(Uri address) onLink;

  /// Shown where the device can't show the player, with the reason if there is one.
  final Widget Function(String? problem) instead;

  @override
  State<YoutubePlayer> createState() => _YoutubePlayerState();
}

class _YoutubePlayerState extends State<YoutubePlayer>
    with WidgetsBindingObserver {
  /// YouTube asks for at least this much, in the app's own pixels.
  static const _smallest = Size(200, 200);

  final _place = GlobalKey();
  late final YoutubeFollower _follower = YoutubeFollower(
    where: _where,
    say: (command) => _window?.say(command),
  );
  YoutubeWindow? _window;

  /// Null until the system has answered.
  bool? _hasWindow;
  Rect? _shownAt;
  bool _isCovered = false;
  bool _isAway = false;
  int _timesGone = 0;
  bool _isWatchingFrames = false;

  Wanted? _where() => switch ((widget.videos.video, widget.videos.position)) {
    (final video?, final position?) => (
      youtubeId: video.youtubeId,
      isPlaying: video.isPlaying,
      position: position,
      revision: video.revision,
    ),
    _ => null,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isAway = _isHidden(WidgetsBinding.instance.lifecycleState);
    widget.videos.addListener(_follower.check);
    _follower.addListener(_onFollower);
    unawaited(_open());
  }

  Future<void> _open() async {
    final window = _window = YoutubeWindow(
      onSaid: _follower.onMessage,
      onLink: widget.onLink,
      onGone: _onGone,
    );
    final page = await rootBundle.loadString('youtube/page.html', cache: false);
    if (!mounted || _window != window) return;
    final isOpen = await window.open(page);
    if (!mounted || _window != window) return;
    setState(() => _hasWindow = isOpen);
    _watchFrames();
  }

  void _onGone() {
    _window?.close();
    _window = null;
    // Until the next one is there, nothing can show.
    _hasWindow = null;
    _shownAt = null;
    _follower
      ..isSeen = false
      ..restart();
    // On Android, a screen that closes takes it along.
    if (_isAway) return;
    // Once more, as an update of the web view ends it too. But not without end.
    if (++_timesGone <= 3) {
      unawaited(_open());
    } else {
      setState(() => _hasWindow = false);
    }
  }

  void _onFollower() {
    if (_follower.problem != null) {
      _window?.hide();
      _shownAt = null;
    }
    if (mounted) setState(() {});
  }

  static bool _isHidden(AppLifecycleState? state) => switch (state) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => false,
    _ => true,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAway = _isHidden(state);
    if (!_isAway && _window == null && _timesGone <= 3) unawaited(_open());
    _settle();
  }

  /// Looks after each picture that the app draws. It makes the app draw none itself.
  void _watchFrames() {
    if (_isWatchingFrames) return;
    _isWatchingFrames = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isWatchingFrames = false;
      if (!mounted || _hasWindow != true) return;
      _settle();
      _watchFrames();
    });
  }

  /// Puts the player where its place in the app is now, or away.
  void _settle() {
    final window = _window;
    if (!mounted || window == null || _hasWindow != true) return;
    final (place, isCovered) = _look();
    final to = isCovered || _isAway || _follower.problem != null ? null : place;
    if (to != _shownAt) {
      // It pauses before it goes, and shows before it plays.
      if (to == null) _follower.isSeen = false;
      to == null ? window.hide() : window.show(to);
      _shownAt = to;
    }
    _follower.isSeen = to != null;
    if (isCovered != _isCovered) {
      scheduleMicrotask(() {
        if (mounted) setState(() => _isCovered = isCovered);
      });
    }
  }

  /// Where the player belongs, in pixels of the window, and whether something of the app is
  /// in front of that.
  (Rect?, bool) _look() {
    final box = _place.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return (null, false);
    final view = View.of(context);
    final place = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    if (place.width < _smallest.width || place.height < _smallest.height) {
      return (null, false);
    }
    final inside = place.deflate(3);
    for (var row = 0; row < 5; row++) {
      for (var column = 0; column < 5; column++) {
        final point =
            inside.topLeft +
            Offset(inside.width * column / 4, inside.height * row / 4);
        final hit = HitTestResult();
        WidgetsBinding.instance.hitTestInView(hit, point, view.viewId);
        if (!hit.path.any((entry) => entry.target == box)) return (null, true);
      }
    }
    final scale = view.devicePixelRatio;
    return (
      Rect.fromLTRB(
        (place.left * scale).roundToDouble(),
        (place.top * scale).roundToDouble(),
        (place.right * scale).roundToDouble(),
        (place.bottom * scale).roundToDouble(),
      ),
      false,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.videos.removeListener(_follower.check);
    _window?.close();
    _window = null;
    _follower.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = _follower.problem;
    if (_hasWindow == false || problem != null) {
      return widget.instead(problem?.words);
    }
    final note = _follower.needsPress
        ? 'Press play in the picture to start.'
        : _follower.isPausedHere
        ? 'You paused only for yourself.'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Semantics(
            label: "YouTube's player",
            child: ColoredBox(
              key: _place,
              color: Colors.black,
              child: Center(
                child: Text(
                  _isCovered
                      ? 'Paused for you while something is in front'
                      : _hasWindow == null
                      ? 'Loading YouTube…'
                      : 'Make the window larger to see the video',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ),
            ),
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    note,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.muted,
                    ),
                  ),
                ),
                if (_follower.isPausedHere)
                  TextButton(
                    onPressed: _follower.goOn,
                    child: const Text('Go on with the others'),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
