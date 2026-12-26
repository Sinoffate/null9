import 'package:dbus/dbus.dart';

/// Tells when a Linux desktop locks or unlocks its screen: true for locked.
///
/// Several desktops use a name of their own. A separate locker such as i3lock tells nobody,
/// so nothing here can notice it.
List<Stream<bool>> screenLockChanges(DBusClient client) => [
  for (final (name, path) in const [
    ('org.gnome.ScreenSaver', '/org/gnome/ScreenSaver'),
    ('org.cinnamon.ScreenSaver', '/org/cinnamon/ScreenSaver'),
    ('org.mate.ScreenSaver', '/org/mate/ScreenSaver'),
    ('org.xfce.ScreenSaver', '/org/xfce/ScreenSaver'),
    ('org.freedesktop.ScreenSaver', '/ScreenSaver'),
    ('org.freedesktop.ScreenSaver', '/org/freedesktop/ScreenSaver'),
  ])
    DBusSignalStream(
      client,
      sender: name,
      path: DBusObjectPath(path),
      interface: name,
      name: 'ActiveChanged',
      signature: DBusSignature('b'),
    ).map((signal) => signal.values.single.asBoolean()),
];
