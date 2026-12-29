import 'dart:async';

import '../api/models.dart';
import 'game_activity.dart';
import 'game_sharing.dart';

/// Tells the server which game this person plays, while they are signed in.
class ActivityNews {
  ActivityNews(this._games, this._send) {
    _games
      ..addListener(_onChange)
      ..open();
  }

  final GameSharing _games;
  final void Function(Json message) _send;

  /// The server takes a change every 4 seconds from each device, and drops more.
  static const _pause = Duration(seconds: 5);

  GameActivity? _told;
  Timer? _wait;

  void _onChange() {
    final now = _games.current;
    if (now == _told) return;
    // The end is told at once, because the person may have turned this off.
    if (now != null && (_wait?.isActive ?? false)) return;
    _tell(now);
  }

  /// To call after every new connection. The server knows nothing about this device then.
  void reconnected() {
    _told = null;
    if (_games.current case final now?) _tell(now);
  }

  void _tell(GameActivity? activity) {
    _told = activity;
    _send({'type': 'activity', 'activity': activity?.toJson()});
    if (activity == null) return;
    _wait?.cancel();
    _wait = Timer(_pause, _onChange);
  }

  void dispose() {
    _wait?.cancel();
    _games
      ..removeListener(_onChange)
      ..close();
    if (_told != null) _tell(null);
  }
}
