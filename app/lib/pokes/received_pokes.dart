import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';

/// All the pokes from one person that are still on screen.
class PokesFrom {
  PokesFrom._(this.last, this.at);

  LivePoke last;
  DateTime at;
  int count = 1;

  /// The newest is last.
  final List<String> messages = [];
}

/// The pokes that this person has not closed yet.
class ReceivedPokes extends ChangeNotifier {
  ReceivedPokes({this._now = DateTime.now});

  static const _mostMessages = 5;

  final DateTime Function() _now;

  /// By person, with whoever poked last at the end.
  final Map<String, PokesFrom> _people = {};

  List<PokesFrom> get people => [..._people.values];

  void add(LivePoke poke) {
    final from = _people.remove(poke.userId);
    final now = from ?? PokesFrom._(poke, _now());
    if (from != null) {
      now
        ..last = poke
        ..at = _now()
        ..count += 1;
    }
    if (poke.message.isNotEmpty) {
      now.messages.add(poke.message);
      if (now.messages.length > _mostMessages) now.messages.removeAt(0);
    }
    _people[poke.userId] = now;
    notifyListeners();
  }

  void remove(String userId) {
    if (_people.remove(userId) != null) notifyListeners();
  }

  /// Tells nobody, because the window is closed.
  void clear() => _people.clear();
}
