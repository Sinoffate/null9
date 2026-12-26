@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:test/test.dart';

const shortcuts = 'org.freedesktop.portal.GlobalShortcuts';

/// Stands in for the desktop's shortcut service, on a message bus of its own.
class FakePortal extends DBusObject {
  FakePortal() : super(DBusObjectPath('/org/freedesktop/portal/desktop'));

  var hasShortcuts = true;
  int? answer = 0;
  var trigger = 'Press F9';
  String? registered;
  var configured = 0;
  var bound = <String, String>{};
  late String session;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.freedesktop.host.portal.Registry') {
      registered = call.values.first.asString();
      return DBusMethodSuccessResponse();
    }
    if (call.interface != shortcuts || !hasShortcuts) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'CreateSession':
        session =
            '/org/freedesktop/portal/desktop/session/${_sender(call)}/null9';
        return _reply(call, 0, {'session_handle': DBusString(session)});
      case 'BindShortcuts':
        final list = call.values[1].asArray().map((s) => s.asStruct());
        bound = {
          for (final s in list)
            s.first.asString(): s.last
                .asStringVariantDict()['preferred_trigger']!
                .asString(),
        };
        final code = answer;
        return _reply(call, code, {
          'shortcuts': DBusArray(DBusSignature('(sa{sv})'), [
            for (final name in bound.keys)
              DBusStruct([
                DBusString(name),
                DBusDict.stringVariant({
                  'trigger_description': DBusString(trigger),
                }),
              ]),
          ]),
        });
      case 'ConfigureShortcuts':
        configured++;
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      interface == shortcuts && hasShortcuts
      ? DBusGetPropertyResponse(const DBusUint32(2))
      : DBusMethodErrorResponse.unknownInterface();

  String _sender(DBusMethodCall call) =>
      call.sender!.substring(1).replaceAll('.', '_');

  /// Answers before the call returns, which the service is allowed to do. A null [code]
  /// means that the prompt is still open.
  Future<DBusMethodResponse> _reply(
    DBusMethodCall call,
    int? code,
    Map<String, DBusValue> results,
  ) async {
    final token = call.values.last
        .asStringVariantDict()['handle_token']!
        .asString();
    final path = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/${_sender(call)}/$token',
    );
    if (code != null) {
      await client!.emitSignal(
        path: path,
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        values: [DBusUint32(code), DBusDict.stringVariant(results)],
      );
    }
    return DBusMethodSuccessResponse([path]);
  }

  Future<void> press(String name, {bool down = true, String? inSession}) =>
      emitSignal(shortcuts, down ? 'Activated' : 'Deactivated', [
        DBusObjectPath(inSession ?? session),
        DBusString(name),
        const DBusUint64(0),
        DBusDict.stringVariant(const {}),
      ]);
}

/// A lock screen that is already showing.
class FakeLock extends DBusObject {
  FakeLock() : super(DBusObjectPath('/org/gnome/ScreenSaver'));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async =>
      call.name == 'GetActive'
      ? DBusMethodSuccessResponse([const DBusBoolean(true)])
      : DBusMethodErrorResponse.unknownMethod();
}

void main() {
  late Directory folder;
  late DBusServer server;
  late DBusAddress address;
  late DBusClient desktop;
  late FakePortal portal;
  late PortalWatcher watcher;
  late List<bool> changes;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('null9-bus');
    server = DBusServer();
    address = await server.listenAddress(
      DBusAddress.unix(path: '${folder.path}/bus'),
    );
    desktop = DBusClient(address);
    portal = FakePortal();
    await desktop.registerObject(portal);
    await desktop.requestName('org.freedesktop.portal.Desktop');
    await desktop.requestName('org.gnome.ScreenSaver');
    watcher = PortalWatcher(
      appId: 'test.app',
      connect: () => DBusClient(address),
    );
    changes = [];
    watcher.changes.listen(changes.add);
  });

  tearDown(() async {
    await watcher.stop();
    await desktop.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> lock({required bool locked}) => desktop.emitSignal(
    path: DBusObjectPath('/org/gnome/ScreenSaver'),
    interface: 'org.gnome.ScreenSaver',
    name: 'ActiveChanged',
    values: [DBusBoolean(locked)],
  );

  test('registers the key with and without Shift, Ctrl and Alt', () async {
    final result = await watcher.start(HoldKey.f9);
    expect((result as Watching).chosenByDesktop, 'Press F9');
    expect(portal.registered, 'test.app');
    expect(portal.bound, {
      'talk-f9': 'F9',
      'talk-f9-shift': 'SHIFT+F9',
      'talk-f9-ctrl': 'CTRL+F9',
      'talk-f9-alt': 'ALT+F9',
      'talk-f9-ctrl-shift': 'CTRL+SHIFT+F9',
    });
  });

  test('a release under another combination closes too', () async {
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9-shift');
    await settle();
    expect(watcher.isHeld, isTrue);
    await portal.press('talk-f9', down: false);
    await settle();
    expect(changes, [true, false]);
  });

  test("ignores another app's shortcuts", () async {
    await watcher.start(HoldKey.f9);
    await portal.press(
      'talk-f9',
      inSession: '/org/freedesktop/portal/desktop/session/x/y',
    );
    await settle();
    expect(changes, isEmpty);
  });

  test('ignores signals that do not come from the desktop', () async {
    await watcher.start(HoldKey.f9);
    final stranger = DBusClient(address);
    await stranger.emitSignal(
      path: portal.path,
      interface: shortcuts,
      name: 'Activated',
      values: [
        DBusObjectPath(portal.session),
        const DBusString('talk-f9'),
        const DBusUint64(0),
        DBusDict.stringVariant(const {}),
      ],
    );
    await settle();
    await stranger.close();
    expect(changes, isEmpty);
  });

  test('locking the screen closes', () async {
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9');
    await settle();
    await lock(locked: true);
    await settle();
    expect(changes, [true, false]);
  });

  test('closes and says so when the service goes away', () async {
    await watcher.start(HoldKey.f9);
    final lost = expectLater(watcher.lost, emits(null));
    await portal.press('talk-f9');
    await settle();
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    await lost;
    expect(changes, [true, false]);
  });

  test('closes and says so when the desktop ends the session', () async {
    await watcher.start(HoldKey.f9);
    final lost = expectLater(watcher.lost, emits(null));
    await portal.press('talk-f9');
    await settle();
    await desktop.emitSignal(
      path: DBusObjectPath(portal.session),
      interface: 'org.freedesktop.portal.Session',
      name: 'Closed',
    );
    await lost;
    expect(changes, [true, false]);
  });

  test('stopping closes, and later signals do nothing', () async {
    await watcher.start(HoldKey.f9);
    var lost = 0;
    watcher.lost.listen((_) => lost++);
    await portal.press('talk-f9');
    await settle();
    await watcher.stop();
    await portal.press('talk-f9');
    await settle();
    expect(changes, [true, false]);
    expect(lost, 0);
  });

  test('stopping while the prompt is open ends the wait', () async {
    portal.answer = null;
    final result = watcher.start(HoldKey.f9);
    await settle();
    await watcher.stop();
    expect((await result as CannotWatch).reason, CannotWatchReason.stopped);
  });

  test('stopping right after starting ends the start', () async {
    final result = watcher.start(HoldKey.f9);
    await watcher.stop();
    expect((await result as CannotWatch).reason, CannotWatchReason.stopped);
    expect(portal.bound, isEmpty);
  });

  test('ignores the key when the screen is locked from the start', () async {
    await desktop.registerObject(FakeLock());
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9');
    await settle();
    expect(changes, isEmpty);
    await lock(locked: false);
    await settle();
    await portal.press('talk-f9');
    await settle();
    expect(changes, [true]);
  });

  test('says when the person refuses', () async {
    portal.answer = 1;
    expect(await watcher.start(HoldKey.f9), isA<Refused>());
  });

  test(
    'says when the desktop has no key for it, and hears one chosen later',
    () async {
      portal.trigger = '';
      expect(await watcher.start(HoldKey.f9), isA<NoKeyChosen>());
      expect(await watcher.openDesktopSettings(), isTrue);
      expect(portal.configured, 1);
      await portal.press('talk-f9');
      await settle();
      expect(changes, [true]);
    },
  );

  test('says when the desktop has no shortcut service', () async {
    portal.hasShortcuts = false;
    final result = await watcher.start(HoldKey.f9);
    expect((result as CannotWatch).reason, CannotWatchReason.noShortcutService);
  });

  test('says when no portal runs at all', () async {
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    final result = await watcher.start(HoldKey.f9);
    expect((result as CannotWatch).reason, CannotWatchReason.noShortcutService);
  });

  test('says when the service can not use the button or key', () async {
    for (final trigger in <HoldTrigger>[HoldButton.back, HoldKey.controlLeft]) {
      final result = await watcher.start(trigger);
      expect(
        (result as CannotWatch).reason,
        CannotWatchReason.triggerNotSupported,
      );
    }
  });
}
