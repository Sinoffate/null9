@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/lock_aware_watcher.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:test/test.dart';

class FakeReader implements KeyReader {
  var down = false;

  @override
  bool isDown(HoldTrigger trigger) => down;

  @override
  void close() {}
}

void main() {
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('a held key counts only while the screen is unlocked', () async {
    final folder = await Directory.systemTemp.createTemp('null9-bus');
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(path: '${folder.path}/bus'),
    );
    final desktop = DBusClient(address);
    await desktop.requestName('org.freedesktop.ScreenSaver');
    Future<void> lock({required bool locked}) async {
      await desktop.emitSignal(
        path: DBusObjectPath('/ScreenSaver'),
        interface: 'org.freedesktop.ScreenSaver',
        name: 'ActiveChanged',
        values: [DBusBoolean(locked)],
      );
      await settle();
    }

    final reader = FakeReader();
    final watcher = LockAwareWatcher(
      PollingWatcher(() => reader),
      connect: () => DBusClient(address),
    );
    addTearDown(() async {
      await watcher.stop();
      await desktop.close();
      await server.close();
      await folder.delete(recursive: true);
    });
    final changes = <bool>[];
    watcher.changes.listen(changes.add);
    expect(await watcher.start(HoldKey.v), isA<Watching>());

    reader.down = true;
    await settle();
    expect(changes, [true]);
    await lock(locked: true);
    expect(changes, [true, false]);
    reader.down = false;
    await settle();
    reader.down = true;
    await settle();
    expect(changes, [true, false], reason: 'a password is being typed');
    reader.down = false;
    await settle();
    await lock(locked: false);
    reader.down = true;
    await settle();
    expect(changes, [true, false, true]);

    // Another start can leave out a key that is down already.
    await watcher.start(HoldKey.v, afterRelease: true);
    await settle();
    expect(changes, [true, false, true, false]);
    expect(watcher.isHeld, isFalse);
  });

  test(
    'stopping without waiting for the start leaves nothing running',
    () async {
      final folder = await Directory.systemTemp.createTemp('null9-bus');
      final server = DBusServer();
      final address = await server.listenAddress(
        DBusAddress.unix(path: '${folder.path}/bus'),
      );
      addTearDown(() async {
        await server.close();
        await folder.delete(recursive: true);
      });
      final reader = FakeReader()..down = true;
      final watcher = LockAwareWatcher(
        PollingWatcher(() => reader),
        connect: () => DBusClient(address),
      );
      final result = watcher.start(HoldKey.v);
      await watcher.stop();
      expect((await result as CannotWatch).reason, CannotWatchReason.stopped);
      await settle();
      expect(watcher.isHeld, isFalse);

      // And while it waits for the bus.
      final later = watcher.start(HoldKey.v);
      await Future<void>.delayed(Duration.zero);
      await watcher.stop();
      expect((await later as CannotWatch).reason, CannotWatchReason.stopped);
      await settle();
      expect(watcher.isHeld, isFalse);
    },
  );

  test('works on a desktop without a session bus', () async {
    final reader = FakeReader();
    final watcher = LockAwareWatcher(
      PollingWatcher(() => reader),
      connect: () => DBusClient(DBusAddress.unix(path: '/nonexistent/null9')),
    );
    addTearDown(watcher.stop);
    final result = await watcher
        .start(HoldKey.v)
        .timeout(const Duration(seconds: 5));
    expect(result, isA<Watching>());
    reader.down = true;
    await settle();
    expect(watcher.isHeld, isTrue);
  });
}
