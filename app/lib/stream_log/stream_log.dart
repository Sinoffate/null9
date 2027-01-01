import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../call/stream_details.dart';
import '../call/streaming.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import 'stream_count.dart';
import 'stream_summary.dart';

/// How the last streams of this device went, for the person who streamed alone. All of it
/// comes from what this device knows anyway. Nothing here may be sent or logged.
class StreamLog extends ChangeNotifier {
  StreamLog(
    this._settings,
    this._calls, {
    this._now = DateTime.now,
    this._streamerMode,
  }) {
    _changes.addListener(_look);
    _streamerMode?.addListener(notifyListeners);
  }

  static const _key = 'streams.log';
  static const _most = 10;

  final Settings _settings;
  final CallService _calls;
  final DateTime Function() _now;
  final StreamerMode? _streamerMode;
  late final Listenable _changes = Listenable.merge([
    _calls.streaming.state,
    _calls.state,
    _calls.watching.state,
  ]);

  /// Whose streams these are. Null while nobody is signed in.
  String? _account;

  /// Another one each time that someone signs in.
  Object? _signedIn;
  String? Function(String id)? _titleOf;

  /// The newest first.
  List<StreamSummary> get summaries =>
      _settings.triesLater ? _summaries : const [];
  List<StreamSummary> _summaries = const [];

  /// The stream that has just ended, until the person has looked at it or put it away. It
  /// waits while streamer mode is on, because others may still see the screen.
  StreamSummary? get news =>
      _settings.triesLater && !(_streamerMode?.isOn ?? false) ? _news : null;
  StreamSummary? _news;

  /// What is known about the stream with this id.
  StreamSummary? find(String id) =>
      summaries.where((one) => one.id == id).firstOrNull;

  // The stream that runs

  StreamCount? _count;
  bool _isFromObs = false;
  String? _id;
  String? _channelId;
  String? _title;

  /// Known from when the picture is measured.
  NoPicture? _noPicture;
  StreamSubscription<StreamDetails?>? _measuring;

  /// Takes up what this device has about the streams of [account]. [titleOf] gives the title
  /// of a stream, if it has one.
  void open(String account, {required String? Function(String id) titleOf}) {
    _account = account;
    _signedIn = Object();
    _titleOf = titleOf;
    _summaries = _read(account);
    // They belong to someone else, or are broken.
    if (_summaries.isEmpty && _settings.choice<Object>(_key) != null) _save();
    notifyListeners();
  }

  /// Deletes everything, because the person signs out.
  void close() {
    _account = _signedIn = null;
    _titleOf = null;
    _drop();
    _keep(const []);
  }

  /// Says that the person looks at [summary] now.
  void look(StreamSummary summary) {
    if (_news == summary) dismiss();
  }

  void dismiss() {
    if (_news == null) return;
    _news = null;
    notifyListeners();
  }

  /// Deletes what this device has about one stream. What it returns brings that back, unless
  /// the person has signed out since.
  VoidCallback delete(StreamSummary summary) => _delete([summary]);

  /// Deletes all of it, and returns the same as [delete].
  VoidCallback deleteAll() => _delete(_summaries);

  VoidCallback _delete(List<StreamSummary> gone) {
    final signedIn = _signedIn;
    _keep([
      for (final one in _summaries)
        if (!gone.contains(one)) one,
    ]);
    return () {
      if (signedIn == null || signedIn != _signedIn) return;
      final all = {..._summaries, ...gone}.toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
      _keep(all.take(_most).toList());
    };
  }

  void _keep(List<StreamSummary> summaries) {
    _summaries = summaries;
    if (!summaries.contains(_news)) _news = null;
    _save();
    notifyListeners();
  }

  void _save() => _settings.setChoice(
    _key,
    _summaries.isEmpty ? null : jsonEncode({'of': _account, 'all': _summaries}),
  );

  List<StreamSummary> _read(String account) {
    try {
      return switch (jsonDecode(_settings.choice<String>(_key) ?? '{}')) {
        {'of': final String of, 'all': final List<Object?> all}
            when of == account =>
          [for (final one in all.take(_most)) ?StreamSummary.fromJson(one)],
        _ => const [],
      };
    } on FormatException {
      return const [];
    }
  }

  void _look() {
    final state = _calls.streaming.state.value;
    final isFromObs = _calls.state.value.isStreaming;
    if (!state.isOn && !isFromObs) return _end();
    if (_account == null || !_settings.triesLater) return;
    dismiss();
    if (_count == null) {
      if (!isFromObs && state.phase != StreamPhase.live) return;
      _count = StreamCount(_now());
      _isFromObs = isFromObs;
    }
    final own = _calls.watching.state.value.own;
    _id ??= state.streamId ?? own?.streamId;
    _channelId ??= state.channelId ?? own?.channelId;
    if (_id case final id?) _title = _titleOf?.call(id) ?? _title;
    final viewers = own?.viewers ?? const [];
    _count!.see([for (final one in viewers) one.userId]);
    if (viewers.isEmpty) {
      _stopMeasuring();
    } else if (_measuring == null && _noPicture == null) {
      _measure();
    }
  }

  void _measure() {
    final looks = _isFromObs
        ? null
        : _calls.streaming.measure(every: StreamCount.every);
    if (looks == null) {
      _noPicture = _isFromObs
          ? NoPicture.obs
          : _calls.shareSupport.desktopOffers
          ? NoPicture.wayland
          : NoPicture.graphicsCard;
      return;
    }
    _measuring = looks.listen((details) {
      final isLost =
          _calls.streaming.state.value.phase == StreamPhase.reconnecting;
      // Nothing goes out yet.
      if (details == null && !isLost) return;
      _count?.look(
        _now(),
        isLost
            ? PictureTrouble.lostConnection
            : switch (details!.trouble) {
                StreamTrouble.loss => PictureTrouble.loss,
                StreamTrouble.slowConnection => PictureTrouble.slowConnection,
                StreamTrouble.slowDevice => PictureTrouble.slowDevice,
                // It comes later, but as smoothly.
                StreamTrouble.delay || null => null,
              },
      );
    });
  }

  void _stopMeasuring() {
    unawaited(_measuring?.cancel());
    _measuring = null;
  }

  void _end() {
    final count = _count;
    if (count == null) return;
    final summary = count.end(
      _now(),
      id: _id,
      channelId: _channelId,
      title: _title,
      noPicture: _isFromObs ? NoPicture.obs : _noPicture,
    );
    _drop();
    _news = summary;
    _keep([summary, ..._summaries.take(_most - 1)]);
  }

  /// Forgets the stream that runs, and with it who watches.
  void _drop() {
    _stopMeasuring();
    _count = null;
    _isFromObs = false;
    _id = _channelId = _title = null;
    _noPicture = null;
  }

  @override
  void dispose() {
    _changes.removeListener(_look);
    _streamerMode?.removeListener(notifyListeners);
    _drop();
    super.dispose();
  }
}
