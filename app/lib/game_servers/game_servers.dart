import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../message_body/message_body.dart' show openInBrowser;
import 'game_server.dart';

/// The game servers that the servers of this person show.
class GameServers extends ChangeNotifier {
  GameServers(this._api, {required this.areShownOn});

  final Null9Api _api;

  /// Whether the app shows the game servers of a server. It asks for none otherwise.
  final bool Function(String serverId) areShownOn;

  /// Tests set their own.
  DateTime Function() now = DateTime.now;
  Future<List<InternetAddress>> Function(String host) lookUp =
      InternetAddress.lookup;
  Future<bool> Function(Uri link) openLink = openInBrowser;

  final _panels = <String, GameServerPanel>{};

  /// How far the clock of each server is ahead of this device's.
  final _ahead = <String, Duration>{};
  final _problems = <String, String>{};

  /// What this person asked to restart, and when by the server's clock.
  final _asked = <(String, String), DateTime>{};
  final _loads = <String, int>{};
  int _count = 0;
  bool _isDisposed = false;

  /// Null before they have loaded.
  GameServerPanel? of(String? serverId) => _panels[serverId];

  /// Why they could not be loaded the last time, or null.
  String? problemOf(String? serverId) => _problems[serverId];

  /// Whether the person sees any on that server.
  bool hasAny(String? serverId) =>
      serverId != null &&
      areShownOn(serverId) &&
      (of(serverId)?.gameServers.isNotEmpty ?? false);

  GameServer? find(String? serverId, String id) =>
      of(serverId)?.gameServers.where((one) => one.id == id).firstOrNull;

  /// The time by the clock of that server.
  DateTime clockOf(String? serverId) =>
      now().add(_ahead[serverId] ?? Duration.zero);

  /// When this person asked for a restart that has not begun yet, or null.
  DateTime? askedFor(String? serverId, GameServer one) {
    final asked = _asked[(serverId, one.id)];
    final began = one.lastRestart?.at;
    // The program writes down whole seconds.
    return asked == null ||
            began != null &&
                !began.isBefore(asked.subtract(const Duration(seconds: 2)))
        ? null
        : asked;
  }

  /// Whether this person asked for the last restart since the app started.
  bool isMine(String? serverId, GameServer one) =>
      _asked.containsKey((serverId, one.id));

  /// Loads those of a server, unless they are here already.
  Future<void> look(String serverId) async {
    if (!_panels.containsKey(serverId)) await load(serverId);
  }

  Future<void> load(String serverId) async {
    if (!areShownOn(serverId)) return;
    final load = _loads[serverId] = ++_count;
    bool isOld() => _isDisposed || _loads[serverId] != load;
    try {
      final panel = await _api.gameServers(serverId);
      if (isOld()) return;
      _problems.remove(serverId);
      _panels[serverId] = panel;
      _ahead[serverId] = panel.now.difference(now());
    } on ApiException catch (error) {
      if (isOld()) return;
      if (error.problem == ApiProblem.notFound) {
        // A server from before there were any.
        _problems.remove(serverId);
        _panels[serverId] = GameServerPanel(now: now(), isOn: false);
      } else {
        _problems[serverId] = error.message;
      }
    }
    notifyListeners();
  }

  /// Asks for a restart. It begins within seconds, and the page shows how it goes.
  Future<void> restart(String serverId, String id) async {
    await _api.restartGameServer(serverId, id);
    if (_isDisposed) return;
    _asked[(serverId, id)] = clockOf(serverId);
    notifyListeners();
    unawaited(load(serverId));
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _loads.remove(serverId);
    _problems.remove(serverId);
    _ahead.remove(serverId);
    _asked.removeWhere((key, _) => key.$1 == serverId);
    if (_panels.remove(serverId) != null) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
