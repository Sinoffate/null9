import 'dart:async';

import 'package:dbus/dbus.dart';

import 'hold_trigger.dart';
import 'hold_watcher.dart';
import 'screen_lock.dart';
import 'start_result.dart';

/// Stops another watcher from reporting the key while the screen is locked.
///
/// X11 still tells apps about keys then, so typing a password would open the microphone.
class LockAwareWatcher implements HoldWatcher {
  LockAwareWatcher(this._inner, {DBusClient Function()? connect})
    : _connect = connect ?? DBusClient.session {
    _inner.changes.listen((_) => _update());
  }

  final HoldWatcher _inner;
  final DBusClient Function() _connect;
  final _state = HeldState();
  DBusClient? _client;
  var _locked = false;
  var _turn = 0;

  @override
  Stream<bool> get changes => _state.changes;

  @override
  bool get isHeld => _state.isHeld;

  @override
  Stream<void> get lost => _inner.lost;

  @override
  Future<StartResult> start(HoldTrigger trigger) async {
    // Counted before any wait, so that a later stop() or start() always wins.
    final turn = ++_turn;
    const overtaken = CannotWatch(CannotWatchReason.stopped);
    await _inner.stop();
    await _stopListening();
    if (turn != _turn) return overtaken;
    final client = _client = _tryConnect();
    if (client != null) {
      for (final changes in screenLockChanges(client)) {
        changes.listen((locked) {
          if (!identical(client, _client)) return;
          _locked = locked;
          _update();
        }, onError: (_) {});
      }
      var locked = false;
      try {
        // The bus answers in order, so the subscriptions are in place after this.
        await client.ping().timeout(const Duration(seconds: 1));
        locked = await isScreenLocked(client);
      } on Object {
        // A desktop without a session bus has no lock signal to miss.
      }
      if (turn != _turn) return overtaken;
      if (locked) _locked = true;
    }
    return _inner.start(trigger);
  }

  DBusClient? _tryConnect() {
    try {
      return _connect();
    } on Object {
      return null;
    }
  }

  void _update() => _state.set(_inner.isHeld && !_locked);

  @override
  Future<void> stop() async {
    _turn++;
    await _inner.stop();
    await _stopListening();
  }

  Future<void> _stopListening() async {
    final client = _client;
    _client = null;
    _locked = false;
    try {
      await client?.close();
    } on Object {
      // It never connected.
    }
  }
}
