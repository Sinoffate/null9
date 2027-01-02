import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../shared_saves/world.dart';
import 'shelf.dart';
import 'shelf_api.dart';

/// What is open on the shelf of a server.
@immutable
class ShelfPlace {
  const ShelfPlace(this.gameId, {this.sectionId, this.isWriting = false});

  final String gameId;

  /// The section to look at first, or the one that someone writes. Null for a new one.
  final String? sectionId;
  final bool isWriting;
}

/// The parts of the page "Games", in the order of their tabs.
enum GamesTab {
  shelf('Shelf', 'Game shelf'),
  servers('Servers', 'Game servers'),
  inCommon('In common', 'Games in common');

  const GamesTab(this.text, this.title);

  final String text;

  /// What the page is called where it has only this part.
  final String title;
}

/// The game shelves of the servers that the person is on.
class Shelves extends ChangeNotifier {
  Shelves(this._api, {required this.areShownOn});

  final ShelfApi _api;

  /// Whether the app shows the shelf of a server. It asks for none otherwise.
  final bool Function(String serverId) areShownOn;

  final _shelves = <String, (Shelf, DateTime)>{};
  final _problems = <String, ApiException>{};
  final _stale = <String>{};
  final _games = <String, ShelfGame>{};
  final _gameProblems = <String, ApiException>{};
  final _places = <String, ShelfPlace>{};
  bool _isDisposed = false;

  /// Null before it has loaded.
  Shelf? of(String? serverId) => _shelves[serverId]?.$1;

  /// When [of] was last like on the server.
  DateTime? loadedAt(String? serverId) => _shelves[serverId]?.$2;

  /// Why it could not be loaded the last time, or null.
  ApiException? problemOf(String? serverId) => _problems[serverId];

  /// Whether there is anything to see for this person: a game, or the right to add one.
  bool isThereOn(String? serverId) {
    final shelf = of(serverId);
    return shelf != null &&
        areShownOn(serverId!) &&
        (shelf.canEdit || shelf.games.isNotEmpty);
  }

  /// Null before it has loaded.
  ShelfGame? game(String gameId) => _games[gameId];
  ApiException? problemOfGame(String gameId) => _gameProblems[gameId];

  /// The part of the page "Games" that was opened last. [Session.gamesTab] is the one that
  /// shows, because a server need not have all of them.
  GamesTab get tab => _tab;
  GamesTab _tab = GamesTab.shelf;
  set tab(GamesTab tab) {
    if (tab == _tab) return;
    _tab = tab;
    notifyListeners();
  }

  /// Null for the list of games.
  ShelfPlace? openOn(String? serverId) =>
      serverId == null || !areShownOn(serverId) ? null : _places[serverId];

  /// Asks the person about a text that they would leave without saving it. The page where they
  /// write sets it.
  Future<bool> Function()? mayLeave;

  /// Goes back to what is above the open place: from a text to its game, from a game to the
  /// list.
  Future<void> back(String serverId) async {
    final place = _places[serverId];
    if (place == null) return;
    if (!place.isWriting) return open(serverId, null);
    if (!(await mayLeave?.call() ?? true) || _places[serverId] != place) return;
    open(serverId, ShelfPlace(place.gameId));
  }

  void open(String serverId, ShelfPlace? place) {
    final old = _places[serverId];
    _tab = GamesTab.shelf;
    if (place == null) {
      _places.remove(serverId);
    } else {
      _places[serverId] = place;
      if (old?.gameId != place.gameId) unawaited(loadGame(place.gameId));
    }
    notifyListeners();
  }

  /// From now on, what is here about a server may be out of date.
  void miss(String serverId) {
    _stale.add(serverId);
    if (_shelves.containsKey(serverId)) unawaited(load(serverId));
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _stale.remove(serverId);
    _problems.remove(serverId);
    _places.remove(serverId);
    _loads.remove(serverId);
    _answered[serverId] = ++_count;
    _games.removeWhere((_, game) => game.serverId == serverId);
    if (_shelves.remove(serverId) != null) notifyListeners();
  }

  /// Shows what the server just said about a world, and loads the rest again.
  void worldChanged(WorldPage page) {
    if (_games[page.gameId] case final game?) {
      _games[page.gameId] = game.withWorld(page);
      notifyListeners();
    }
    unawaited(load(page.serverId));
  }

  /// Loads the shelf of a server, unless it is here already.
  Future<void> look(String serverId) async {
    if (!areShownOn(serverId)) return;
    if (_shelves.containsKey(serverId) && !_stale.contains(serverId)) return;
    await load(serverId);
  }

  /// The number of the last load of each server and game, so that an old answer can tell that
  /// it was replaced. An older one may still hold what this person can no longer see.
  final _loads = <String, int>{};
  int _count = 0;

  /// By server, the number of the last load of its shelf that was answered. What was asked for a
  /// game before that may hold what this person can no longer see.
  final _answered = <String, int>{};

  /// Loads the shelf, and the game that is open on it.
  Future<void> load(String serverId) async {
    if (!areShownOn(serverId)) return;
    final load = _loads[serverId] = ++_count;
    final open = _places[serverId]?.gameId;
    final game = open == null ? null : loadGame(open);
    try {
      final shelf = await _api.shelf(serverId);
      if (_isDisposed || _loads[serverId] != load) return;
      _stale.remove(serverId);
      _problems.remove(serverId);
      _shelves[serverId] = (shelf, DateTime.now());
      _answered[serverId] = load;
      _keepOnly(serverId, shelf);
    } on ApiException catch (error) {
      if (_isDisposed || _loads[serverId] != load) return;
      _stale.add(serverId);
      _problems[serverId] = error;
      if (_isGone(error)) {
        _answered[serverId] = ++_count;
        _shelves.remove(serverId);
        _games.removeWhere((_, game) => game.serverId == serverId);
      }
    }
    notifyListeners();
    await game;
  }

  /// Whether the server said that there is nothing for this person any more. Anything else, such
  /// as an answer that took too long, says nothing about that, so what was there stays.
  static bool _isGone(ApiException error) =>
      error.problem == ApiProblem.notFound ||
      error.problem == ApiProblem.forbidden;

  /// Drops what this person could see before and can't see now.
  void _keepOnly(String serverId, Shelf shelf) {
    final listed = {for (final game in shelf.games) game.id: game};
    _games
      ..removeWhere(
        (id, game) => game.serverId == serverId && !listed.containsKey(id),
      )
      ..updateAll(
        (id, game) =>
            game.serverId == serverId ? game.withOnly(listed[id]!) : game,
      );
    // Nobody can write any more, so the page is the one to read.
    if (_places[serverId] case ShelfPlace(:final gameId, isWriting: true)
        when !shelf.canEdit) {
      _places[serverId] = ShelfPlace(gameId);
    }
  }

  Future<void> loadGame(String gameId) async {
    final load = _loads[gameId] = ++_count;
    bool isOld() => _isDisposed || _loads[gameId] != load;
    try {
      final game = await _api.game(gameId);
      if (isOld() || load < (_answered[game.serverId] ?? 0)) return;
      _games[gameId] = game;
      _gameProblems.remove(gameId);
    } on ApiException catch (error) {
      if (isOld()) return;
      _gameProblems[gameId] = error;
      if (_isGone(error)) _games.remove(gameId);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
