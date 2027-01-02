@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:screenshot/screenshot.dart';
import 'package:test/test.dart';

/// Stands in for the desktop's screenshot service, on a message bus of its own.
class FakePortal extends DBusObject {
  FakePortal() : super(DBusObjectPath('/org/freedesktop/portal/desktop'));

  var hasScreenshots = true;

  /// Null keeps its window open.
  int? answer = 0;
  var uri = '';
  var isInteractive = false;
  final asked = Completer<void>();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != 'org.freedesktop.portal.Screenshot' ||
        !hasScreenshots) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    final options = call.values.last.asStringVariantDict();
    isInteractive = options['interactive']!.asBoolean();
    final sender = call.sender!.substring(1).replaceAll('.', '_');
    final path = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/$sender/'
      '${options['handle_token']!.asString()}',
    );
    if (answer case final code?) {
      await client!.emitSignal(
        path: path,
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        values: [
          DBusUint32(code),
          DBusDict.stringVariant({if (code == 0) 'uri': DBusString(uri)}),
        ],
      );
    }
    if (!asked.isCompleted) asked.complete();
    return DBusMethodSuccessResponse([path]);
  }
}

void main() {
  late Directory folder;
  late DBusServer server;
  late DBusClient desktop;
  late FakePortal portal;
  late PortalScreenshot screenshot;
  late File file;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('null9-bus');
    server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(path: '${folder.path}/bus'),
    );
    desktop = DBusClient(address);
    portal = FakePortal();
    await desktop.registerObject(portal);
    await desktop.requestName('org.freedesktop.portal.Desktop');
    screenshot = PortalScreenshot(connect: () => DBusClient(address));
    file = File('${folder.path}/Screenshot from today.png');
    await file.writeAsBytes([1, 2, 3]);
    portal.uri = file.uri.toString();
  });

  tearDown(() async {
    await desktop.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  test('gives the picture, and leaves no file behind', () async {
    expect(await screenshot.take(), [1, 2, 3]);
    expect(portal.isInteractive, isTrue);
    expect(await file.exists(), isFalse);
  });

  test('leaves no file behind if it is too large', () async {
    final opened = await file.open(mode: FileMode.append);
    await opened.truncate(PortalScreenshot.maxBytes + 1);
    await opened.close();
    await expectLater(screenshot.take(), throwsA(NoScreenshot.failed));
    expect(await file.exists(), isFalse);
  });

  test('never removes a file from before', () async {
    await file.setLastModified(DateTime(2020));
    expect(await screenshot.take(), [1, 2, 3]);
    expect(await file.exists(), isTrue);
  });

  test('says that the person closed the window', () async {
    portal.answer = 1;
    await expectLater(screenshot.take(), throwsA(NoScreenshot.canceled));
  });

  test('says that the desktop refused', () async {
    portal.answer = 2;
    await expectLater(screenshot.take(), throwsA(NoScreenshot.failed));
  });

  test('says that this desktop has no such service', () async {
    portal.hasScreenshots = false;
    await expectLater(screenshot.take(), throwsA(NoScreenshot.noService));
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    await expectLater(screenshot.take(), throwsA(NoScreenshot.noService));
  });

  test('says that there is no message bus', () async {
    final alone = PortalScreenshot(
      connect: () => DBusClient(DBusAddress.unix(path: '${folder.path}/none')),
    );
    await expectLater(alone.take(), throwsA(NoScreenshot.noService));
  });

  test('stops waiting when the service goes away', () async {
    portal.answer = null;
    final result = expectLater(screenshot.take(), throwsA(NoScreenshot.failed));
    await portal.asked.future;
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    await result;
  });

  test('reads only a file on this computer', () async {
    for (final uri in [
      'https://example.org/picture.png',
      'file://other/picture.png',
      folder.uri.toString(),
      '${folder.uri}missing.png',
    ]) {
      portal.uri = uri;
      await expectLater(
        screenshot.take(),
        throwsA(NoScreenshot.failed),
        reason: uri,
      );
    }
  });
}
