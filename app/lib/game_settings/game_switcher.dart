import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../activity/installed_games.dart';
import '../activity/running_programs.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkeys.dart';
import '../state/call_volumes.dart';
import '../state/settings.dart';
import '../voice_input/game_voice.dart';
import '../voice_input/voice_input.dart';
import 'game_choices.dart';

/// Uses the settings that a person made for a game while it runs, and the normal ones again
/// once it ends.
///
/// It looks at the running programs only while it is on and a game has settings, and tells
/// nobody what it finds. It shares nothing with `GameSharing`, so neither turns on the
/// other. [VoiceInput.useForGame] makes sure that no switch opens the microphone.
class GameSwitcher extends ChangeNotifier {
  GameSwitcher(
    this.settings, {
    required this.voice,
    required this.hotkeys,
    required this.switchesKeys,
    this.findPrograms = _findPrograms,
    this.findGames = _findGames,
    this.isThere = _isThere,
  });

  final Settings settings;
  final VoiceInput voice;

  /// Null where there are no keys to press.
  final Hotkeys? hotkeys;

  /// Whether the talk key and what opens the microphone switch too. Not on Wayland, where
  /// the desktop would ask the person each time.
  final bool switchesKeys;
  final Future<Map<int, String>> Function() findPrograms;

  /// What is installed. Only for when the person picks a game.
  final Future<List<Game>> Function() findGames;
  final Future<bool> Function(String path) isThere;

  static Future<Map<int, String>> _findPrograms() =>
      Isolate.run(findRunningPrograms);
  static Future<List<Game>> _findGames() => Isolate.run(findInstalledGames);
  static Future<bool> _isThere(String path) async =>
      await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

  static const _lookEvery = Duration(seconds: 10);

  static const _on = 'games.switches';
  static const _choices = 'games.choices';

  /// Off until the person turns it on. It is among what comes after 0.5.0.
  bool get isOn => settings.triesLater && (settings.choice<bool>(_on) ?? false);
  set isOn(bool isOn) => settings.setChoice(_on, isOn ? true : null);

  /// The games with settings of their own. The one that changed last is at the end.
  List<GameChoices> get games {
    final saved = settings.choice<String>(_choices);
    if (saved != _read) {
      _read = saved;
      _games = _parse(saved);
    }
    return _games;
  }

  String? _read;
  List<GameChoices> _games = const [];

  static List<GameChoices> _parse(String? saved) {
    try {
      final list = jsonDecode(saved ?? '[]');
      return List.unmodifiable([
        if (list is List)
          for (final one in list) ?GameChoices.fromJson(one),
      ]);
    } on FormatException {
      // Someone changed the file by hand.
      return const [];
    }
  }

  /// Keeps [choices], in place of what the same game had.
  void keep(GameChoices choices) => _save([
    for (final other in games)
      if (other.game != choices.game) other,
    choices,
  ]);

  void remove(Game game) => _save([
    for (final other in games)
      if (other.game != game) other,
  ]);

  /// Removes what was kept about people.
  void forgetPeople() => _save([for (final one in games) one.withoutPeople()]);

  void _save(List<GameChoices> games) =>
      settings.setChoice(_choices, games.isEmpty ? null : jsonEncode(games));

  /// The game whose settings count now.
  Game? get playing => _inUse?.game;
  GameChoices? _inUse;

  Map<int, String> _programs = const {};

  /// The games with settings that run, in the order in which they were first seen.
  List<Game> _running = const [];
  bool _isSignedIn = false;
  bool _isRunning = false;
  Timer? _next;

  bool isRunning(Game game) => _running.contains(game);

  /// Changes whenever it starts or stops, so that an older look can tell.
  int _round = 0;

  /// Someone is signed in, so there can be a call.
  void open() {
    if (_isSignedIn) return;
    _isSignedIn = true;
    settings.addListener(_onSettings);
    _onSettings();
  }

  void close() {
    if (!_isSignedIn) return;
    _isSignedIn = false;
    settings.removeListener(_onSettings);
    _onSettings();
  }

  void _onSettings() {
    final shouldRun = _isSignedIn && isOn && games.isNotEmpty;
    if (shouldRun != _isRunning) {
      _isRunning = shouldRun;
      _round++;
      _next?.cancel();
      _programs = const {};
      if (shouldRun) unawaited(_look());
    }
    _update();
  }

  Future<void> _look() async {
    final round = _round;
    try {
      final programs = await findPrograms();
      if (round != _round) return;
      _programs = programs;
    } on Object {
      // Nothing that a person could do about it. The next look may work.
      if (round != _round) return;
    }
    _update(hasLooked: true);
    _next = Timer(_lookEvery, () => unawaited(_look()));
  }

  /// If it did not just look, then something else changed than what runs.
  void _update({bool hasLooked = false}) {
    final all = {for (final one in games) one.game: one};
    final now = {for (final path in _programs.values) ?gameAt(path, all.keys)};
    final before = _running;
    _running = [
      ...before.where(now.contains),
      ...now.where((game) => !before.contains(game)),
    ];
    final next = all[_running.lastOrNull];
    if (next != _inUse) {
      final last = playing;
      _use(
        next,
        why: !hasLooked
            ? 'the settings for ${(last ?? next!.game).name} changed'
            : next == null || before.contains(next.game)
            ? '${last!.name} ended'
            : '${next.game.name} started',
      );
    } else if (listEquals(_running, before)) {
      return;
    }
    notifyListeners();
  }

  void _use(GameChoices? next, {required String why}) {
    _inUse = next;
    settings.choicesForNow = next == null
        ? const {}
        : CallVolumes.forNow(
            people: next.people,
            everyone: next.everyone,
            soundboards: next.soundboards,
          );
    final own = next?.voice;
    final taken = switchesKeys ? hotkeyOn(own?.talkKey) : null;
    voice.useForGame(
      own == null
          ? null
          : GameVoice(
              mode: switchesKeys ? own.mode : null,
              talkKey: switchesKeys && taken == null ? own.talkKey : null,
              joinSounds: own.joinSounds,
            ),
      why: why,
      notice: taken == null
          ? null
          : 'The talk key for this game is the hotkey for "${taken.title}" '
                'already, so ${voice.normalKey == null ? 'push to talk has no key' : 'your normal talk key stays'}.',
    );
  }

  /// The hotkey that uses [key]. One press must not do two things, so the game goes without.
  HotkeyUse? hotkeyOn(HoldTrigger? key) => key == null
      ? null
      : hotkeys?.choices
            .usersOf(Hotkey(key), talkKey: null, besides: HotkeyAction.talk)
            .firstOrNull;

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
