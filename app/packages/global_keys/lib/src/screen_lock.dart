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
