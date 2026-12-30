import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'models.dart';
import 'tournament_api.dart';
import 'tournament_words.dart';

/// A match that the person can play from now on.
typedef ReadyMatch = ({
  String serverId,
  String channelId,

  /// Of the tournament.
  String id,
  int number,

  /// Such as "You play Vee now".
  String title,

  /// Which match of which tournament it is.
  String detail,
});

/// The tournaments that are on screen, kept up to date.
class Tournaments extends ChangeNotifier {
  Tournaments(this._api);

  final TournamentApi _api;

  /// By server.
  late final lists = KeptFresh<List<TournamentSummary>>(
    _api.list,
    notifyListeners,
  );

  /// By the id of the tournament.
  late final whole = KeptFresh<Tournament>(_api.get, notifyListeners);

  bool _isOnTab = false;

  /// Whether the page "Events" shows tournaments, and not events.
  bool get isOnTab => _isOnTab;
  set isOnTab(bool isOnTab) {
    _isOnTab = isOnTab;
    notifyListeners();
  }

  final Map<String, String> _open = {};

  /// The one that the page shows on a server. Null for the list.
  String? openOn(String serverId) => _open[serverId];

  void open(String serverId, String id) {
    _open[serverId] = id;
    _isOnTab = true;
    notifyListeners();
  }

  void close(String serverId) {
    _open.remove(serverId);
    notifyListeners();
  }

  /// To call when one tournament of a server changed, or any may have without an [id].
  void changed(String serverId, [String? id]) {
    lists.changed(serverId);
    if (id != null) return whole.changed(id);
    whole.allChanged();
  }

  /// Changes a tournament and shows the answer at once. Throws an [ApiException].
  Future<Tournament> change(
    Future<Tournament> Function(TournamentApi api) change,
  ) async {
    final now = await change(_api);
    whole.put(now.id, now);
    return now;
  }

  /// Tables that the person heard of. Many of their matches can be played at any time, so
  /// only the first one is news.
  final Set<String> _toldTables = {};

  /// What to tell about a match that the server says can be played now. Null if there is
  /// nothing to tell, or no longer. With [again] also for a table that was told already.
  Future<ReadyMatch?> newsOf(
    String serverId,
    String id,
    int number,
    TournamentWords Function(Tournament of) wordsFor, {
    bool again = false,
  }) async {
    final Tournament of;
    try {
      of = await _api.get(id);
    } on ApiException {
      // It stands in the list, too.
      return null;
    }
    final words = wordsFor(of);
    final match = of.matches.elementAtOrNull(number);
    if (match == null ||
        !match.isNext ||
        match.result != null ||
        !of.plays(words.ownId, match)) {
      return null;
    }
    if (!of.isBracket && !_toldTables.add(id) && !again) return null;
    return (
      serverId: serverId,
      channelId: of.channelId,
      id: id,
      number: number,
      title: 'You play ${words.opponentIn(match)} now',
      detail: of.isBracket ? '${words.match(match)}, ${of.title}' : of.title,
    );
  }

  @override
  void dispose() {
    lists.dispose();
    whole.dispose();
    super.dispose();
  }
}

/// Answers of the server by their id. Those on screen are loaded again when they change, and
/// the others once someone looks at them.
class KeptFresh<T extends Object> {
  KeptFresh(this._load, this._onChange);

  final Future<T> Function(String id) _load;
  final void Function() _onChange;

  final Map<String, T> _known = {};
  final Map<String, ApiException> _problems = {};

  /// In how many places each one shows.
  final Map<String, int> _shown = {};
  final Set<String> _stale = {};
  final Set<String> _loading = {};
  final Map<String, Timer> _later = {};
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 10);

  T? operator [](String id) => _known[id];

  /// Why the last try did not work out. The next one comes by itself, unless it [isGone].
  ApiException? problemOf(String id) => _problems[id];

  /// Whether it was deleted, or the person may no longer see it.
  bool isGone(String id) => switch (_problems[id]?.problem) {
    ApiProblem.notFound || ApiProblem.forbidden => true,
    _ => false,
  };

  /// Loads it, and keeps it up to date until [hide].
  void show(String id) {
    _shown[id] = (_shown[id] ?? 0) + 1;
    if (!_known.containsKey(id) || _stale.contains(id)) unawaited(_run(id));
  }

  void hide(String id) {
    final left = (_shown[id] ?? 1) - 1;
    if (left > 0) {
      _shown[id] = left;
      return;
    }
    _shown.remove(id);
    _later.remove(id)?.cancel();
  }

  void changed(String id) {
    if (!_known.containsKey(id) &&
        !_shown.containsKey(id) &&
        !_loading.contains(id)) {
      return;
    }
    _stale.add(id);
    if (_shown.containsKey(id)) unawaited(_run(id));
  }

  void allChanged() =>
      {..._known.keys, ..._shown.keys, ..._loading}.forEach(changed);

  /// Takes a newer one that came in another way.
  void put(String id, T value) {
    if (_isDisposed) return;
    // The one that is on its way may be from before.
    if (_loading.contains(id)) _stale.add(id);
    _known[id] = value;
    _problems.remove(id);
    _onChange();
  }

  /// Tries again now.
  void retry(String id) => unawaited(_run(id));

  Future<void> _run(String id) async {
    _later.remove(id)?.cancel();
    // The one that is running starts over.
    if (!_loading.add(id)) return;
    do {
      _stale.remove(id);
      try {
        final value = await _load(id);
        if (_isDisposed) return;
        if (_stale.contains(id) && _known.containsKey(id)) continue;
        _known[id] = value;
        _problems.remove(id);
      } on ApiException catch (error) {
        if (_isDisposed) return;
        _problems[id] = error;
        if (isGone(id)) _known.remove(id);
      }
      _onChange();
    } while (_stale.contains(id) && _shown.containsKey(id));
    _loading.remove(id);
    if (_problems.containsKey(id)) {
      _stale.add(id);
      if (_shown.containsKey(id) && !isGone(id)) {
        _later[id] = Timer(_pause, () => _run(id));
      }
    }
  }

  void dispose() {
    _isDisposed = true;
    for (final timer in _later.values) {
      timer.cancel();
    }
  }
}
