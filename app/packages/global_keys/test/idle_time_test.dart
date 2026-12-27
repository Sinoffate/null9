import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/idle_time.dart';
import 'package:global_keys/src/x11_reader.dart';
import 'package:test/test.dart';

/// Answers as GNOME does, or as [answer] says.
class _Monitor extends DBusObject {
  _Monitor() : super(DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'));

  DBusMethodResponse answer = DBusMethodSuccessResponse([
    const DBusUint64(1200500),
  ]);

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async =>
      call.interface == 'org.gnome.Mutter.IdleMonitor' &&
          call.name == 'GetIdletime'
      ? answer
      : DBusMethodErrorResponse.unknownMethod();
}

void main() {
  test('is unknown where nothing can say', () async {
    expect(await KeySystem.none.idleTime(), isNull);
  });

  test('on Windows, starts again when the clock of 32 bits does', () {
    expect(windowsIdle(now: 5000, last: 2000), const Duration(seconds: 3));
    expect(
      windowsIdle(now: 1000, last: 0xffffffff - 999),
      const Duration(seconds: 2),
    );
    // Input that came between the two questions.
    expect(windowsIdle(now: 2000, last: 2005), Duration.zero);
  });

  group('on Wayland', () {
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
    Future<Duration?> read() => desktopIdle(() => DBusClient(address));

    test('comes from GNOME', () async {
      final monitor = _Monitor();
      await desktop.requestName('org.gnome.Mutter.IdleMonitor');
      await desktop.registerObject(monitor);
      expect(await read(), const Duration(milliseconds: 1200500));
      monitor.answer = DBusMethodErrorResponse.failed();
      expect(await read(), isNull);
      monitor.answer = DBusMethodSuccessResponse([const DBusString('long')]);
      expect(await read(), isNull);
    }, testOn: 'linux');

    test('is unknown on other desktops, and without a bus', () async {
      expect(await read(), isNull);
      expect(
        await desktopIdle(
          () => DBusClient(DBusAddress.unix(path: '${folder.path}/none')),
        ),
        isNull,
      );
    }, testOn: 'linux');
  }, testOn: 'linux');

  test(
    'on X11, starts again with any key',
    () async {
      Future<void> press() async {
        final result = await Process.run('xdotool', ['key', 'w']);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      // Xvfb starts again when its last client leaves.
      final client = X11Reader.open();
      addTearDown(client.close);
      await press();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final idle = (await KeySystem.x11.idleTime())!;
      expect(idle.inMilliseconds, inInclusiveRange(1400, 5000));
      await press();
      expect((await KeySystem.x11.idleTime())!.inMilliseconds, lessThan(1000));
    },
    testOn: 'linux',
    skip: Platform.environment['NULL9_TEST_X11'] == '1'
        ? false
        : 'set NULL9_TEST_X11=1 on an X11 server that nobody is using',
  );

  test('on Windows, is a time that goes on', () async {
    final first = await KeySystem.windows.idleTime();
    expect(first, isNotNull);
    expect(first, greaterThanOrEqualTo(Duration.zero));
  }, testOn: 'windows');
}
