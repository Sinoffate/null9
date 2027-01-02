import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'game_news.dart';

/// The games with news of each server.
class NewsLists extends ChangeNotifier {
  NewsLists(this._api, {required this.areShownOn});

  final Null9Api _api;

  /// Whether the app shows them for a server. It asks for none otherwise.
  final bool Function(String serverId) areShownOn;

  final _lists = <String, NewsGames>{};
  final _problems = <String, String>{};

  /// The number of the last load of each server, so that an old answer can tell that it was
  /// replaced.
  final _loads = <String, int>{};
  int _count = 0;

  /// The servers where there was something to see.
  final _used = <String>{};
  bool _isDisposed = false;

  /// Null before they have loaded. Asks for them once someone needs them.
  NewsGames? of(String? serverId) {
    if (serverId == null || !areShownOn(serverId)) return null;
    if (!_loads.containsKey(serverId)) unawaited(load(serverId));
    return _lists[serverId];
  }

  /// Whether there is anything to choose or to take off. Once there was, it stays, so that
  /// the page doesn't close under someone who takes off the last game.
  bool isUsedOn(String? serverId) {
    final list = of(serverId);
    if (list == null) return false;
    if (list.isOn || list.games.isNotEmpty) _used.add(serverId!);
    return _used.contains(serverId);
  }

  /// Why they could not be loaded the last time, or null.
  String? problemOf(String? serverId) => _problems[serverId];

  Future<void> load(String serverId) async {
    if (!areShownOn(serverId)) return;
    final load = _loads[serverId] = ++_count;
    bool isOld() => _isDisposed || _loads[serverId] != load;
    try {
      final list = await _api.gameNews.list(serverId);
      if (isOld()) return;
      final hadProblem = _problems.remove(serverId) != null;
      if (_lists[serverId] == list && !hadProblem) return;
      _lists[serverId] = list;
    } on ApiException catch (error) {
      if (isOld()) return;
      _problems[serverId] = error.message;
    }
    notifyListeners();
  }

  /// Loads them again if they were needed before.
  void miss(String serverId) {
    if (_loads.containsKey(serverId)) unawaited(load(serverId));
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _loads.remove(serverId);
    _lists.remove(serverId);
    _problems.remove(serverId);
    _used.remove(serverId);
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
