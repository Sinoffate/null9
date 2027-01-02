import 'package:dbus/dbus.dart';

/// Whether a Linux desktop answers when an app asks if it is light or dark. "No preference"
/// counts as an answer, because that is what GNOME says while it is light.
Future<bool> desktopSaysLightOrDark(DBusClient Function() connect) async {
  DBusClient? client;
  try {
    client = connect();
    final answer = await client
        .callMethod(
          destination: 'org.freedesktop.portal.Desktop',
          path: DBusObjectPath('/org/freedesktop/portal/desktop'),
          interface: 'org.freedesktop.portal.Settings',
          name: 'Read',
          values: const [
            DBusString('org.freedesktop.appearance'),
            DBusString('color-scheme'),
          ],
          replySignature: DBusSignature('v'),
        )
        .timeout(const Duration(seconds: 5));
    // One in another, as Flutter's own question for it expects.
    return answer.values.single.asVariant().asVariant() is DBusUint32;
  } on Object {
    return false;
  } finally {
    try {
      await client?.close();
    } on Object {
      // It never connected.
    }
  }
}
