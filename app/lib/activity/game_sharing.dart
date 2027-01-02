import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';
import 'game_activity.dart';
import 'game_door.dart';
import 'installed_games.dart' as installed;
import 'installed_games.dart' show Game, SteamGame, findInstalledGames;
import 'running_programs.dart';

/// Knows which game this person plays, if they want others to see it. While they don't, it
/// looks at nothing on the computer.
class GameSharing extends ChangeNotifier {
  GameSharing(
    this.settings, {
    this.findGames = _findGames,
    this.findSteamGames = _findSteamGames,
    this.findPrograms = _findPrograms,
    this.door,
    this.clock = DateTime.now,
  });

  final Settings settings;
  final Future<List<Game>> Function() findGames;
  final Future<Map<int, String>> Function() findPrograms;

  /// For someone who chooses a game from a list, whether they share what they play or not.
  /// Nobody else learns what it finds.
  final Future<List<SteamGame>> Function() findSteamGames;

  /// Null where games can't tell anything.
  final GameDoor? door;
  final DateTime Function() clock;

  static Future<List<Game>> _findGames() => Isolate.run(findInstalledGames);
  static Future<List<SteamGame>> _findSteamGames() =>
      Isolate.run(installed.findSteamGames);
  static Future<Map<int, String>> _findPrograms() =>
      Isolate.run(findRunningPrograms);

  static const _lookEvery = Duration(seconds: 10);

  /// How many looks at the running programs come before the next at what is installed.
  static const _looksForNewGames = 60;

  static const _shared = 'games.shared';
  static const _withDetails = 'games.details';
  static const _picked = 'games.picked';
  static const _added = 'games.added';

  /// Whether others see when this person plays one of the games they picked. Off until they
  /// turn it on.
  bool get isOn => settings.choice<bool>(_shared) ?? false;
  set isOn(bool isOn) => settings.setChoice(_shared, isOn ? true : null);

  /// Whether they also see what the game says about itself.
  bool get hasDetails => settings.choice<bool>(_withDetails) ?? true;
  set hasDetails(bool has) =>
      settings.setChoice(_withDetails, has ? null : false);

  /// The games that this person added, and then those found on this computer, by name. Null
  /// before the first look.
  List<Game>? get games => _installed == null ? null : _all;
  List<Game> get _all => [...added, ...?_installed];

  List<Game> get added => [
    for (final game in _readList(_added))
      if (game case {
        'name': final String name,
        'program': final String program,
      })
        Game.program(name, program),
  ];

  /// Whether others may see this game. None are until the person picks them, also those found
  /// later.
  bool isPicked(Game game) => _pickedNames.contains(game.name);

  Set<String> get _pickedNames => {..._readList(_picked).whereType<String>()};

  void setPicked(Game game, {required bool isPicked}) {
    final names = _pickedNames;
    isPicked ? names.add(game.name) : names.remove(game.name);
    _saveList(_picked, names.toList());
  }

  /// How many of [games] others may see.
  int get pickedCount {
    final names = _pickedNames;
    return _all.where((game) => names.contains(game.name)).length;
  }

  /// Picks every game known now, or none at all. Games found later still start off.
  void setAllPicked({required bool arePicked}) => _saveList(
    _picked,
    arePicked
        ? {..._pickedNames, for (final game in _all) game.name}.toList()
        : const [],
  );

  /// Counts the program at [path] as a game from now on, and picks it.
  void add(String name, String path) {
    for (final game in added) {
      if (game.program == path) remove(game);
    }
    final game = Game.program(name, path);
    _saveAdded([...added, game]);
    setPicked(game, isPicked: true);
  }

  void remove(Game game) {
    setPicked(game, isPicked: false);
    _saveAdded([
      for (final other in added)
        if (other != game) other,
    ]);
  }

  void _saveAdded(List<Game> games) => _saveList(_added, [
    for (final game in games) {'name': game.name, 'program': game.program},
  ]);

  List<Object?> _readList(String name) {
    try {
      final list = jsonDecode(settings.choice<String>(name) ?? '[]');
      return list is List ? list : const [];
    } on FormatException {
      return const [];
    }
  }

  void _saveList(String name, List<Object?> list) =>
      settings.setChoice(name, list.isEmpty ? null : jsonEncode(list));

  /// What others may see now. Null while there is nothing to show.
  GameActivity? get current => _current;
  GameActivity? _current;

  List<Game>? _installed;
  Map<int, String> _programs = const {};

  /// The games that run, and when each was first seen.
  Map<Game, DateTime> _running = const {};

  /// Whether any game runs, also one that nobody else sees.
  bool get seesGame => _running.isNotEmpty;

  /// What each process says about its game.
  final _details = <int, GameDetails>{};

  bool _isSignedIn = false;
  bool _isRunning = false;
  Timer? _next;
  int _looks = 0;

  /// Changes whenever it starts or stops, so that an older look can tell.
  int _round = 0;

  /// Someone is signed in, so there are others who could see it.
  void open() {
    _isSignedIn = true;
    settings.addListener(_onSettings);
    _onSettings();
  }

  void close() {
    _isSignedIn = false;
    settings.removeListener(_onSettings);
    _onSettings();
  }

  void _onSettings() {
    final shouldRun = _isSignedIn && isOn;
    if (shouldRun != _isRunning) {
      _isRunning = shouldRun;
      _round++;
      _next?.cancel();
      if (shouldRun) {
        _looks = 0;
        unawaited(_look());
      } else {
        _installed = null;
        _programs = const {};
        _running = const {};
        _closeDoor();
        _update();
        notifyListeners();
      }
    } else if (shouldRun) {
      _needsDoor ? _openDoor() : _closeDoor();
      _update();
      // The list of games may be another one.
      notifyListeners();
    }
  }

  Future<void> _look() async {
    final round = _round;
    if (_needsDoor) _openDoor();
    var isNew = false;
    try {
      if (_looks++ % _looksForNewGames == 0) {
        final found = await findGames();
        if (round != _round) return;
        found.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        isNew = !listEquals(found, _installed);
        _installed = found;
      }
      final programs = await findPrograms();
      if (round != _round) return;
      _programs = programs;
    } on Object {
      // Nothing that a person could do about it. The next look may work.
      if (round != _round) return;
    }
    _update();
    if (isNew) notifyListeners();
    _next = Timer(_lookEvery, () => unawaited(_look()));
  }

  /// Discord may miss what games say meanwhile, so not before there is a game to show.
  bool get _needsDoor => hasDetails && _pickedNames.isNotEmpty;

  void _openDoor() => unawaited(door?.open(_onDetails));

  void _closeDoor() {
    unawaited(door?.close());
    _details.clear();
  }

  void _onDetails(int process, GameDetails? details) {
    if (!_isRunning) return;
    if (details == null) {
      if (_details.remove(process) == null) return;
    } else {
      _details[process] = details;
    }
    _update();
  }

  /// Works out what others may see from everything known now.
  void _update() {
    final sawGame = seesGame;
    final games = _all;
    final now = clock();
    final running = <Game, DateTime>{};
    final processes = <Game, List<int>>{};
    for (final MapEntry(key: process, value: path) in _programs.entries) {
      final game = gameAt(path, games);
      if (game == null) continue;
      running[game] = _running[game] ?? now;
      (processes[game] ??= []).add(process);
    }
    _running = running;
    final picked = _pickedNames;
    MapEntry<Game, DateTime>? newest;
    for (final entry in running.entries) {
      if (!picked.contains(entry.key.name)) continue;
      if (newest == null || entry.value.isAfter(newest.value)) newest = entry;
    }
    final next = newest == null
        ? null
        : GameActivity(
            name: newest.key.name,
            since: newest.value,
            more:
                [
                  for (final process in processes[newest.key]!)
                    ?_details[process],
                ].firstOrNull ??
                const GameDetails(),
          );
    if (next == _current && seesGame == sawGame) return;
    _current = next;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_isSignedIn) close();
    super.dispose();
  }
}
