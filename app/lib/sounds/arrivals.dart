import 'dart:async';

import '../call/call_service.dart';

/// Works out when to say that someone came into the call.
///
/// Whoever loses the connection for a moment and comes back is not new, and several people
/// at once count as one arrival.
class Arrivals {
  /// How long someone can be gone without being new again. The media server takes a while
  /// to notice that a connection is lost, and the app then needs a moment to come back.
  static const grace = Duration(seconds: 15);

  /// How long nobody else is announced after someone was, or after this person joined.
  static const pause = Duration(seconds: 2);

  /// Everyone in the call, by [CallPerson.id]. Whoever is gone has a timer that forgets
  /// them.
  final _known = <String, Timer?>{};
  Timer? _pausing;

  /// Begins a call with the [people] who are there already.
  void start(List<CallPerson> people) {
    stop();
    _note(people);
    _pause();
  }

  /// Answers whether to say that someone came, now that [people] are in the call.
  ///
  /// Don't ask while this device has no connection, because it sees nobody then.
  bool update(List<CallPerson> people) {
    final isNew = _note(people);
    if (!isNew || _pausing != null) return false;
    _pause();
    return true;
  }

  bool _note(List<CallPerson> people) {
    final here = {
      for (final person in people)
        if (!person.isMe) person.id,
    };
    for (final id in _known.keys) {
      if (here.contains(id)) continue;
      _known[id] ??= Timer(grace, () => _known.remove(id));
    }
    var isNew = false;
    for (final id in here) {
      if (!_known.containsKey(id)) isNew = true;
      _known[id]?.cancel();
      _known[id] = null;
    }
    return isNew;
  }

  void _pause() => _pausing = Timer(pause, () => _pausing = null);

  void stop() {
    for (final timer in _known.values) {
      timer?.cancel();
    }
    _known.clear();
    _pausing?.cancel();
    _pausing = null;
  }
}
