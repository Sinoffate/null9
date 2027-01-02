import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import 'models.dart';

/// What has loaded of the wall of one server.
class _Wall {
  _Wall(this.messages, this.reachesTo, this.day);

  /// Those with a picture on the wall, the newest first.
  List<Message> messages;

  /// The place of the oldest message that was asked for. Zero once nothing older is left.
  int reachesTo;

  /// The day on which it was loaded, for [yearAgo].
  final DateTime day;
  Message? yearAgo;
}

/// The photo walls of the servers that the person is on, and what they are told about their
/// own pictures there.
class PhotoWall extends ChangeNotifier {
  PhotoWall(this._api, {required this._isOn, this._now = DateTime.now});

  final Null9Api _api;

  /// Whether the person sees any of this yet.
  final bool Function() _isOn;
  final DateTime Function() _now;

  /// By server.
  final _walls = <String, _Wall>{};
  final _stale = <String>{};
  final _loading = <String>{};
  final _loadingOlder = <String, Future<void>>{};
  final _problems = <String, ApiException>{};

  /// What changed while a wall was on its way. The answer may not have it yet.
  final _since = <String, List<Message>>{};
  bool _isDisposed = false;

  /// Null before it has loaded.
  List<WallPicture>? of(String serverId) => switch (_walls[serverId]) {
    final wall? => [for (final one in wall.messages) ...picturesOnWall(one)],
    null => null,
  };

  /// The first picture from this day last year, if there is one.
  WallPicture? yearAgo(String serverId) => switch (_walls[serverId]?.yearAgo) {
    final message? => picturesOnWall(message).firstOrNull,
    null => null,
  };

  bool hasMore(String serverId) => (_walls[serverId]?.reachesTo ?? 0) > 0;

  /// Why the last try did not work out.
  ApiException? problemOf(String serverId) => _problems[serverId];

  DateTime get _today {
    final now = _now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Whether [load] would find anything new.
  bool isStale(String serverId) =>
      _stale.contains(serverId) || _walls[serverId]?.day != _today;

  /// From now on, what is here about a server may be out of date.
  void miss(String serverId) {
    if (!_walls.containsKey(serverId) && !_problems.containsKey(serverId)) {
      return;
    }
    _stale.add(serverId);
    _problems.remove(serverId);
    notifyListeners();
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _walls.remove(serverId);
    _stale.remove(serverId);
    _problems.remove(serverId);
    _since.remove(serverId);
    _news = [
      for (final one in _news)
        if (one.serverId != serverId) one,
    ];
    notifyListeners();
  }

  /// Gets the newest pictures, and as many older ones as were here before.
  Future<void> load(String serverId) async {
    if (!_loading.add(serverId)) return;
    _stale.remove(serverId);
    _problems.remove(serverId);
    final since = _since[serverId] = [];
    final before = _walls[serverId]?.messages.lastOrNull?.seq;
    final day = _today;
    try {
      final yearAgo = _askYearAgo(serverId, day);
      final messages = <Message>[];
      MessagePage page;
      do {
        page = await _api.wall(serverId, before: messages.lastOrNull?.seq);
        messages.addAll(page.messages);
      } while (page.hasMore && before != null && messages.last.seq > before);
      final found = await yearAgo;
      // The person left the server meanwhile.
      if (_isDisposed || _since[serverId] != since) return;
      _walls[serverId] = _Wall(
        messages,
        page.hasMore ? messages.last.seq : 0,
        day,
      )..yearAgo = found;
      _since.remove(serverId);
      for (final message in since) {
        apply(serverId, message);
      }
    } on ApiException catch (error) {
      _problems[serverId] = error;
    } finally {
      _loading.remove(serverId);
      if (_since[serverId] == since) _since.remove(serverId);
      notifyListeners();
    }
  }

  Future<Message?> _askYearAgo(String serverId, DateTime day) async {
    final from = DateTime(day.year - 1, day.month, day.day);
    // There was no 29 February.
    if (from.day != day.day) return null;
    try {
      return await _api.firstOnWall(
        serverId,
        from: from,
        until: DateTime(from.year, from.month, from.day + 1),
      );
    } on ApiException {
      // The rest of the wall does without it.
      return null;
    }
  }

  /// Gets the next older pictures. Throws an [ApiException].
  Future<void> loadOlder(String serverId) =>
      _loadingOlder[serverId] ??= _loadOlder(serverId)
          // Without the braces it would wait for itself.
          .whenComplete(() {
            _loadingOlder.remove(serverId);
          });

  Future<void> _loadOlder(String serverId) async {
    final wall = _walls[serverId];
    if (wall == null || wall.reachesTo == 0) return;
    final page = await _api.wall(serverId, before: wall.reachesTo);
    // It was loaded again meanwhile.
    if (_isDisposed || _walls[serverId] != wall) return;
    final known = {for (final one in wall.messages) one.id};
    wall
      ..messages = [
        ...wall.messages,
        for (final one in page.messages)
          if (!known.contains(one.id)) one,
      ]
      ..reachesTo = page.hasMore ? page.messages.last.seq : 0;
    notifyListeners();
  }

  /// Loads as much as it takes to have [message] here. Throws an [ApiException].
  Future<void> reach(String serverId, Message message) async {
    if (isStale(serverId)) await load(serverId);
    if (_problems[serverId] case final problem?) throw problem;
    while ((_walls[serverId]?.reachesTo ?? 0) > message.seq) {
      await loadOlder(serverId);
    }
  }

  /// Takes in any message that is new or has changed.
  void apply(String serverId, Message message) {
    _since[serverId]?.add(message);
    final up = picturesOnWall(message);
    final news = [
      for (final one in _news)
        if (one.messageId != message.id ||
            up.any((picture) => picture.file.id == one.file.id))
          one,
    ];
    final hasNews = news.length != _news.length;
    _news = news;
    final hasChanged = _applyToWall(serverId, message, isUp: up.isNotEmpty);
    if (hasNews || hasChanged) notifyListeners();
  }

  bool _applyToWall(String serverId, Message message, {required bool isUp}) {
    final wall = _walls[serverId];
    if (wall == null) return false;
    final yearAgo = wall.yearAgo;
    final day = wall.day;
    final sent = message.createdAt;
    if (message.id == yearAgo?.id
        ? !isUp
        : isUp &&
              (sent.year, sent.month, sent.day) ==
                  (day.year - 1, day.month, day.day)) {
      if (!isUp) wall.yearAgo = null;
      unawaited(_findYearAgo(serverId, wall));
    } else if (message.id == yearAgo?.id) {
      wall.yearAgo = message;
    }
    final others = [
      for (final one in wall.messages)
        if (one.id != message.id) one,
    ];
    final wasUp = others.length != wall.messages.length;
    if (isUp && message.seq >= wall.reachesTo) {
      final at = others.indexWhere((one) => one.seq < message.seq);
      others.insert(at < 0 ? others.length : at, message);
    } else if (!wasUp) {
      return !isUp && message.id == yearAgo?.id;
    }
    wall.messages = others;
    return true;
  }

  Future<void> _findYearAgo(String serverId, _Wall wall) async {
    wall.yearAgo = await _askYearAgo(serverId, wall.day);
    notifyListeners();
  }

  // What the person is told

  List<PutUpPicture> _news = const [];
  final _arrivals = StreamController<List<PutUpPicture>>.broadcast();

  /// Pictures of this person that others put on a wall, the oldest first. Those that someone
  /// put up from one message are together.
  List<List<PutUpPicture>> get news {
    final groups = <(String, String), List<PutUpPicture>>{};
    for (final one in _news) {
      (groups[(one.messageId, one.putBy)] ??= []).add(one);
    }
    return [...groups.values];
  }

  /// Each of them once, when it gets here.
  Stream<List<PutUpPicture>> get arrivals => _arrivals.stream;

  Future<void> loadNews() async {
    if (!_isOn()) return;
    try {
      final news = await _api.wallNews();
      if (_isDisposed) return;
      final known = {for (final one in _news) one.file.id};
      final fresh = [
        for (final one in news)
          if (!known.contains(one.file.id)) one,
      ];
      _news = news;
      if (fresh.isNotEmpty) _arrivals.add(fresh);
      notifyListeners();
    } on ApiException {
      // An older server has no wall. Otherwise the next connection asks again.
    }
  }

  /// The person knows about these now.
  Future<void> sawNews(List<PutUpPicture> seen) async {
    final ids = [for (final one in seen) one.file.id];
    _news = [
      for (final one in _news)
        if (!ids.contains(one.file.id)) one,
    ];
    notifyListeners();
    try {
      await _api.sawWallNews(ids);
    } on ApiException {
      // They are told once more, at the next start.
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_arrivals.close());
    super.dispose();
  }
}
