import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../activity/installed_games.dart';
import '../api/null9_api.dart';
import '../state/settings.dart';
import 'models.dart';
import 'steam_link.dart';

/// Where a game in someone's list came from.
enum GameSource { steam, epic, steamAccount, byHand, elsewhere }

/// One line of someone's list.
typedef MyGame = ({
  SharedGame game,
  Set<GameSource> sources,

  /// Whether others can compare it, or will once the person shares their games.
  bool isPicked,

  /// Whether it turned up after the person shared their games, and waits for them to pick it.
  bool isNew,
});

/// This person's games, and which of them others may compare with theirs. Whatever is not
/// shared stays on this device.
class MyGames extends ChangeNotifier {
  MyGames({
    required this._api,
    required this._settings,
    required this._accountId,
    this._findInstalled,
    this.steam,
  });

  final Null9Api _api;
  final Settings _settings;
  final String _accountId;

  /// Null where the app can't find games, such as on a phone.
  final Future<List<Game>> Function()? _findInstalled;

  final SteamLink? steam;

  bool get findsInstalled => _findInstalled != null;

  /// The most that the server takes at once.
  static const mostAtOnce = 1000;

  static String _byHandOf(String accountId) => 'my_games.by_hand.$accountId';
  static String _leftOutOf(String accountId) => 'my_games.left_out.$accountId';

  /// Forgets what this device keeps about the games of an account.
  static void forget(Settings settings, String accountId) {
    for (final name in [_byHandOf(accountId), _leftOutOf(accountId)]) {
      if (settings.choice<String>(name) != null) settings.setChoice(name, null);
    }
  }

  List<SharedGame> _installed = const [];

  /// What the server has, by folded name. Null until it has said so.
  Map<String, SharedGame>? _shared;

  /// Shared, but not from what this device knows, and seen since the page opened. They stay in the list after
  /// the person takes them out, so that they can take that back.
  final _elsewhere = <String, SharedGame>{};

  bool _isDisposed = false;

  /// By name. Null until everything has loaded.
  List<MyGame>? get games => _games;
  List<MyGame>? _games;

  bool get isSharing => _shared?.isNotEmpty ?? false;
  int get picked => _games?.where((game) => game.isPicked).length ?? 0;
  int get waiting => _games?.where((game) => game.isNew).length ?? 0;

  /// Throws an [ApiException] if the server did not say what is shared.
  Future<void> load() async {
    final finding = _find();
    final shared = await _api.myGames();
    _installed = await finding;
    _setShared({for (final game in shared) game.folded: game});
  }

  Future<List<SharedGame>> _find() async {
    try {
      return [
        for (final game in await _findInstalled?.call() ?? const <Game>[])
          SharedGame(game.name, steamApp: game.steamApp),
      ];
    } on Object {
      // Nothing that a person could do about it. They can still add games by hand.
      return const [];
    }
  }

  void _setShared(Map<String, SharedGame> shared) {
    _shared = shared;
    _update();
  }

  /// Works out the list again, after Steam gave another one.
  void refresh() => _update();

  void _update() {
    final shared = _shared;
    if (shared == null || _isDisposed) return;
    final found = <String, SharedGame>{};
    final sources = <String, Set<GameSource>>{};
    void add(SharedGame game, GameSource source) {
      final known = found[game.folded];
      found[game.folded] = known == null || known.steamApp == null
          ? SharedGame(known?.name ?? game.name, steamApp: game.steamApp)
          : known;
      (sources[game.folded] ??= {}).add(source);
    }

    for (final game in _installed) {
      add(game, game.steamApp == null ? GameSource.epic : GameSource.steam);
    }
    for (final game in steam?.last?.games ?? const <SharedGame>[]) {
      add(game, GameSource.steamAccount);
    }
    for (final name in _readNames(_byHandOf(_accountId))) {
      add(SharedGame(name), GameSource.byHand);
    }
    for (final MapEntry(key: folded, value: game) in shared.entries) {
      if (!found.containsKey(folded)) _elsewhere[folded] = game;
    }
    for (final MapEntry(key: folded, value: game) in _elsewhere.entries) {
      if (!found.containsKey(folded)) add(game, GameSource.elsewhere);
    }
    final leftOut = _leftOut;
    _games = [
      for (final folded in found.keys.toList()..sort())
        (
          game: found[folded]!,
          sources: sources[folded]!,
          isPicked: shared.isEmpty
              ? !leftOut.contains(folded)
              : shared.containsKey(folded),
          isNew:
              shared.isNotEmpty &&
              !shared.containsKey(folded) &&
              !leftOut.contains(folded),
        ),
    ];
    notifyListeners();
  }

  /// The folded names of games that the person decided not to share.
  Set<String> get _leftOut => {..._readNames(_leftOutOf(_accountId))};

  void _setLeftOut(Iterable<SharedGame> games, {required bool isLeftOut}) {
    final names = _leftOut;
    for (final game in games) {
      isLeftOut ? names.add(game.folded) : names.remove(game.folded);
    }
    _saveNames(_leftOutOf(_accountId), names);
  }

  List<String> _readNames(String setting) {
    try {
      final list = jsonDecode(_settings.choice<String>(setting) ?? '[]');
      return list is List ? [...list.whereType<String>()] : const [];
    } on FormatException {
      return const [];
    }
  }

  void _saveNames(String setting, Iterable<String> names) => _settings
      .setChoice(setting, names.isEmpty ? null : jsonEncode([...names]));

  /// Lets others compare the games that are picked, for someone who shares none so far.
  Future<void> share() => _add([
    for (final (:game, sources: _, :isPicked, isNew: _) in _games!)
      if (isPicked) game,
  ]);

  /// Shares every game that waits.
  Future<void> shareNew() => _add([
    for (final (:game, sources: _, isPicked: _, :isNew) in _games!)
      if (isNew) game,
  ]);

  /// Forgets the whole list on the server. The person's choices stay on this device.
  Future<void> stop() async {
    await _api.stopSharingGames();
    _setShared(const {});
  }

  /// Before the person shares their games, this only notes the choice on this device.
  Future<void> setPicked(SharedGame game, {required bool isPicked}) async {
    if (isSharing) {
      if (isPicked) return _add([game]);
      await _api.changeMyGames(remove: [game.name]);
      _setLeftOut([game], isLeftOut: true);
      _setShared({...?_shared}..remove(game.folded));
    } else {
      _setLeftOut([game], isLeftOut: !isPicked);
      _update();
    }
  }

  /// Adds a game that the person typed. It counts as picked.
  Future<void> addByHand(String name) async {
    final game = SharedGame(name);
    final names = _readNames(_byHandOf(_accountId));
    if (!names.any((other) => foldedName(other) == game.folded)) {
      _saveNames(_byHandOf(_accountId), [...names, name]);
    }
    _update();
    await setPicked(game, isPicked: true);
  }

  /// Takes out a game that the person typed.
  Future<void> removeByHand(SharedGame game) async {
    final isOnlyByHand = _games!.any(
      (one) =>
          one.game.folded == game.folded &&
          setEquals(one.sources, {GameSource.byHand}),
    );
    if (isOnlyByHand) {
      if (_shared!.containsKey(game.folded)) {
        await _api.changeMyGames(remove: [game.name]);
      }
      _elsewhere.remove(game.folded);
      _setLeftOut([game], isLeftOut: false);
    }
    _saveNames(_byHandOf(_accountId), [
      for (final name in _readNames(_byHandOf(_accountId)))
        if (foldedName(name) != game.folded) name,
    ]);
    _setShared(
      isOnlyByHand ? ({...?_shared}..remove(game.folded)) : {...?_shared},
    );
  }

  /// Sends them in parts. What arrived counts, also if a later part does not.
  Future<void> _add(List<SharedGame> games) async {
    for (var start = 0; start < games.length; start += mostAtOnce) {
      final part = games.sublist(start, min(start + mostAtOnce, games.length));
      await _api.changeMyGames(add: part);
      _setLeftOut(part, isLeftOut: false);
      _setShared({...?_shared, for (final game in part) game.folded: game});
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    steam?.cancel();
    super.dispose();
  }
}
