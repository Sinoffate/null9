import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/light_or_dark.dart';
import 'package:test/test.dart';

/// Answers with [answer] when asked for the colour scheme.
class _Portal extends DBusObject {
  _Portal() : super(DBusObjectPath('/org/freedesktop/portal/desktop'));

  DBusMethodResponse answer = _says(const DBusUint32(1));

  static DBusMethodResponse _says(DBusValue value) =>
      DBusMethodSuccessResponse([DBusVariant(DBusVariant(value))]);

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async =>
      call.interface == 'org.freedesktop.portal.Settings' &&
          call.name == 'Read' &&
          call.values.first.asString() == 'org.freedesktop.appearance' &&
          call.values.last.asString() == 'color-scheme'
      ? answer
      : DBusMethodErrorResponse.unknownMethod();
}

void main() {
  test('Windows and Android always say it', () async {
    expect(await KeySystem.windows.saysLightOrDark(), isTrue);
    expect(await KeySystem.none.saysLightOrDark(), isTrue);
  });

  group('on Linux', () {
    late DBusServer server;
    late DBusClient desktop;
    late DBusAddress address;
    late Directory folder;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('null9-bus');
      server = DBusServer();
      address = await server.listenAddress(
        DBusAddress.unix(path: '${folder.path}/bus'),
      );
      desktop = DBusClient(address);
    });
    tearDown(() async {
      await desktop.close();
      await server.close();
      await folder.delete(recursive: true);
    });
    Future<bool> ask() => desktopSaysLightOrDark(() => DBusClient(address));

    test('the desktop says it, also without a preference', () async {
      final portal = _Portal();
      await desktop.requestName('org.freedesktop.portal.Desktop');
      await desktop.registerObject(portal);
      expect(await ask(), isTrue);
      portal.answer = _Portal._says(const DBusUint32(0));
      expect(await ask(), isTrue);
    });

    test('it does not say it', () async {
      expect(await ask(), isFalse);
      final portal = _Portal()..answer = DBusMethodErrorResponse.failed();
      await desktop.requestName('org.freedesktop.portal.Desktop');
      await desktop.registerObject(portal);
      expect(await ask(), isFalse);
      portal.answer = _Portal._says(const DBusString('dark'));
      expect(await ask(), isFalse);
      expect(
        await desktopSaysLightOrDark(
          () => DBusClient(DBusAddress.unix(path: '${folder.path}/none')),
        ),
        isFalse,
      );
    });
  }, testOn: 'linux');
}
