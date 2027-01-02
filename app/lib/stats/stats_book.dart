import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'models.dart';

class _Stats {
  /// Null before the server said so.
  bool? hasJoined;
  GroupStats? last;

  /// The month that the person chose. Null for the current one.
  String? month;
  ApiException? problem;

  /// The last request, so that an older answer does not win.
  Object? asked;
}

/// The stats of the servers that the person is on.
class StatsBook extends ChangeNotifier {
  StatsBook(this._api);

  final Null9Api _api;
  final _servers = <String, _Stats>{};
  bool _isDisposed = false;

  /// Null before it has loaded.
  bool? hasJoined(String serverId) => _servers[serverId]?.hasJoined;

  /// Why the last try did not work out.
  ApiException? problemOf(String serverId) => _servers[serverId]?.problem;

  /// Such as "2026-12". Null before anything has loaded.
  String? monthOf(String serverId) {
    final stats = _servers[serverId];
    return stats?.month ?? stats?.last?.month;
  }

  /// Those of the month on screen. Null before they have loaded.
  GroupStats? of(String serverId) {
    final stats = _servers[serverId];
    final last = stats?.last;
    return last?.month == monthOf(serverId) ? last : null;
  }

  /// The next month with numbers before the one on screen.
  String? earlier(String serverId) {
    final month = monthOf(serverId);
    return _servers[serverId]?.last?.months
        .where((one) => one.compareTo(month!) < 0)
        .firstOrNull;
  }

  /// The next one after it.
  String? later(String serverId) {
    final month = monthOf(serverId);
    return _servers[serverId]?.last?.months
        .where((one) => one.compareTo(month!) > 0)
        .lastOrNull;
  }

  /// Gets a month, or the current one for null. Nothing announces a change, so a page does
  /// this whenever it opens.
  Future<void> load(String serverId, {String? month}) async {
    final stats = _servers[serverId] ??= _Stats();
    final asked = stats.asked = Object();
    stats
      ..month = month
      ..problem = null;
    notifyListeners();
    GroupStats? answer;
    ApiException? problem;
    try {
      answer = await _api.stats(serverId, month: month);
    } on ApiException catch (error) {
      problem = error;
    }
    if (stats.asked != asked) return;
    stats.problem = problem;
    if (problem == null) {
      stats
        ..hasJoined = answer != null
        ..last = answer;
    }
    notifyListeners();
  }

  /// Tries the same again.
  Future<void> reload(String serverId) =>
      load(serverId, month: _servers[serverId]?.month);

  /// Throws an [ApiException].
  Future<void> join(String serverId) async {
    await _api.joinStats(serverId, terms: statsTerms);
    final stats = _servers[serverId] ??= _Stats();
    stats
      ..hasJoined = true
      ..last = null;
    await load(serverId);
  }

  /// Throws an [ApiException].
  Future<void> leave(String serverId) async {
    await _api.leaveStats(serverId);
    _servers[serverId] = _Stats()..hasJoined = false;
    notifyListeners();
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _servers.remove(serverId)?.asked = null;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
