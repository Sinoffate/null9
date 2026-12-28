import 'dart:async';

import '../call/call_service.dart';

/// Works out when to say that someone came into the call, or left it.
///
/// Whoever loses the connection for a moment and comes back did neither, and several
/// people at once count as one.
class ComingsAndGoings {
  ComingsAndGoings({required this.onCome, required this.onGo});

  final void Function() onCome;
  final void Function() onGo;

  /// How long someone whose connection was lost can be away before they have left. The
  /// media server takes a while to notice, and their app then needs a moment to come back.
  static const grace = Duration(seconds: 15);

  /// How long nobody else is announced after someone was. Coming and going each have
  /// their own.
  static const pause = Duration(seconds: 2);

  /// Everyone in the call, by [CallPerson.id]. Whoever lost the connection has a timer.
  final _known = <String, Timer?>{};
  Timer? _comePause;
  Timer? _goPause;

  /// Begins a call with everyone who is there already.
  void start(CallState state) {
    stop();
    _comePause = Timer(pause, () => _comePause = null);
    update(state);
  }

  /// Don't call this while this device has no connection, because it sees nobody then.
  void update(CallState state) {
    final here = {
      for (final person in state.people)
        // Someone who left can still have the keys for a moment.
        if (!person.isMe && person.isConnected) person.id,
    };
    for (final id in [..._known.keys]) {
      if (here.contains(id)) continue;
      if (state.gone.contains(id)) {
        _forget(id);
      } else {
        _known[id] ??= Timer(grace, () => _forget(id));
      }
    }
    var isNew = false;
    for (final id in here) {
      if (!_known.containsKey(id)) isNew = true;
      _known[id]?.cancel();
      _known[id] = null;
    }
    if (!isNew || _comePause != null) return;
    _comePause = Timer(pause, () => _comePause = null);
    onCome();
  }

  void _forget(String id) {
    _known.remove(id)?.cancel();
    if (_goPause != null) return;
    _goPause = Timer(pause, () => _goPause = null);
    onGo();
  }

  void stop() {
    for (final timer in _known.values) {
      timer?.cancel();
    }
    _known.clear();
    _comePause?.cancel();
    _goPause?.cancel();
    _comePause = _goPause = null;
  }
}
