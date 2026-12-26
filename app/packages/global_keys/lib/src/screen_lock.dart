import 'dart:async';

import 'package:dbus/dbus.dart';

const _services = [
  ('org.gnome.ScreenSaver', '/org/gnome/ScreenSaver'),
  ('org.cinnamon.ScreenSaver', '/org/cinnamon/ScreenSaver'),
  ('org.mate.ScreenSaver', '/org/mate/ScreenSaver'),
  ('org.xfce.ScreenSaver', '/org/xfce/ScreenSaver'),
  ('org.freedesktop.ScreenSaver', '/ScreenSaver'),
  ('org.freedesktop.ScreenSaver', '/org/freedesktop/ScreenSaver'),
];

/// Tells when a Linux desktop locks or unlocks its screen: true for locked.
///
/// Several desktops use a name of their own. A separate locker such as i3lock tells nobody,
/// so nothing here can notice it.
List<Stream<bool>> screenLockChanges(DBusClient client) => [
  for (final (name, path) in _services)
    DBusSignalStream(
      client,
      sender: name,
      path: DBusObjectPath(path),
      interface: name,
      name: 'ActiveChanged',
      signature: DBusSignature('b'),
    ).map((signal) => signal.values.single.asBoolean()),
];

/// Whether the screen is locked now. False if nothing on this desktop can say.
Future<bool> isScreenLocked(DBusClient client) async {
  final answers = await Future.wait([
    for (final (name, path) in _services) _isActive(client, name, path),
  ]);
  return answers.contains(true);
}

Future<bool> _isActive(DBusClient client, String name, String path) async {
  try {
    final answer = await client
        .callMethod(
          destination: name,
          path: DBusObjectPath(path),
          interface: name,
          name: 'GetActive',
          replySignature: DBusSignature('b'),
          // Asking must not start a locker that this desktop does not use.
          noAutoStart: true,
        )
        .timeout(const Duration(seconds: 1));
    return answer.values.single.asBoolean();
  } on Object {
    return false;
  }
}

/// Follows whether the screen is locked, from [start] until [stop].
class ScreenLock {
  ScreenLock(this._connect);

  final DBusClient Function() _connect;
  final _changes = StreamController<bool>.broadcast(sync: true);
  DBusClient? _client;
  var _isLocked = false;
  var _turn = 0;

  bool get isLocked => _isLocked;
  Stream<bool> get changes => _changes.stream;

  /// Returns false if a later [stop] or [start] overtook it.
  Future<bool> start() async {
    // Counted before any wait, so that a later stop() or start() always wins.
    final turn = ++_turn;
    await _disconnect();
    if (turn != _turn) return false;
    final client = _client = _tryConnect();
    if (client == null) return true;
    for (final changes in screenLockChanges(client)) {
      changes.listen((locked) {
        if (identical(client, _client)) _set(locked);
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
    if (turn != _turn) return false;
    if (locked) _set(true);
    return true;
  }

  Future<void> stop() {
    _turn++;
    return _disconnect();
  }

  void _set(bool locked) {
    if (locked == _isLocked) return;
    _isLocked = locked;
    _changes.add(locked);
  }

  DBusClient? _tryConnect() {
    try {
      return _connect();
    } on Object {
      return null;
    }
  }

  Future<void> _disconnect() async {
    final client = _client;
    _client = null;
    _isLocked = false;
    try {
      await client?.close();
    } on Object {
      // It never connected.
    }
  }
}
