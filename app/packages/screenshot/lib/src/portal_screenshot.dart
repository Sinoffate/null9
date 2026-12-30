import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

/// Why there is no picture.
enum NoScreenshot implements Exception {
  /// The person closed the desktop's window.
  canceled,

  /// This desktop has no service for it.
  noService,

  /// The desktop refused, or its picture could not be read.
  failed,
}

const _portal = 'org.freedesktop.portal.Desktop';
final _path = DBusObjectPath('/org/freedesktop/portal/desktop');

/// Asks a Wayland desktop for a picture, through the Screenshot portal. The desktop shows a
/// window of its own, where the person picks what is in it.
class PortalScreenshot {
  PortalScreenshot({DBusClient Function()? connect})
    : _connect = connect ?? DBusClient.session;

  final DBusClient Function() _connect;

  /// More than any picture of a screen.
  static const maxBytes = 200 * 1024 * 1024;

  /// Answers with the file that the desktop made, usually a PNG. The desktop leaves it in a
  /// folder, so this removes it: nothing stays unless the person saves it. Throws a
  /// [NoScreenshot].
  Future<Uint8List> take() async {
    // File systems can keep times in whole seconds.
    final asked = DateTime.now().subtract(const Duration(seconds: 2));
    final uri = await _ask();
    if (!uri.isScheme('file') || uri.hasAuthority && uri.host.isNotEmpty) {
      throw NoScreenshot.failed;
    }
    final file = File(uri.toFilePath());
    try {
      final about = await file.stat();
      if (about.type != FileSystemEntityType.file) throw NoScreenshot.failed;
      try {
        if (about.size > maxBytes) throw NoScreenshot.failed;
        return await file.readAsBytes();
      } finally {
        // An older file is not a picture that was made for this.
        if (about.modified.isAfter(asked)) await _remove(file);
      }
    } on FileSystemException {
      throw NoScreenshot.failed;
    }
  }

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // The desktop has removed it, or lets nobody else do it.
    }
  }

  Future<Uri> _ask() async {
    final DBusClient client;
    try {
      client = _connect();
    } on Object {
      throw NoScreenshot.noService;
    }
    try {
      await client.ping();
      final sender = client.uniqueName.substring(1).replaceAll('.', '_');
      final request = DBusObjectPath(
        '/org/freedesktop/portal/desktop/request/$sender/null9_screenshot',
      );
      final answer = Completer<DBusSignal>();
      final answers =
          DBusSignalStream(
            client,
            sender: _portal,
            path: request,
            interface: 'org.freedesktop.portal.Request',
            name: 'Response',
            signature: DBusSignature('ua{sv}'),
          ).listen((signal) {
            if (!answer.isCompleted) answer.complete(signal);
          });
      final ends = client.nameOwnerChanged.listen((event) {
        if (event.name == _portal &&
            event.newOwner == null &&
            !answer.isCompleted) {
          answer.completeError(NoScreenshot.failed);
        }
      });
      // Nobody waits for it yet if the call fails.
      answer.future.ignore();
      try {
        // The bus answers in order, so both are listening after this.
        await client.ping();
        await client.callMethod(
          destination: _portal,
          path: _path,
          interface: 'org.freedesktop.portal.Screenshot',
          name: 'Screenshot',
          values: [
            // The window it belongs to. Flutter can't name its window here.
            const DBusString(''),
            DBusDict.stringVariant(const {
              'handle_token': DBusString('null9_screenshot'),
              'interactive': DBusBoolean(true),
            }),
          ],
        );
        // This takes as long as the person does.
        final [code, results] = (await answer.future).values;
        switch (code.asUint32()) {
          case 0:
            final uri = results.asStringVariantDict()['uri'];
            return Uri.parse(uri!.asString());
          case 1:
            throw NoScreenshot.canceled;
          case _:
            throw NoScreenshot.failed;
        }
      } finally {
        await answers.cancel();
        await ends.cancel();
      }
    } on NoScreenshot {
      rethrow;
    } on DBusUnknownInterfaceException {
      throw NoScreenshot.noService;
    } on DBusUnknownMethodException {
      throw NoScreenshot.noService;
    } on DBusServiceUnknownException {
      throw NoScreenshot.noService;
    } on SocketException {
      throw NoScreenshot.noService;
    } on Object {
      throw NoScreenshot.failed;
    } finally {
      await client.close();
    }
  }
}
