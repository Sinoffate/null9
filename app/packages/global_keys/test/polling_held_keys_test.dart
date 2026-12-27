@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/polling_held_keys.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:global_keys/src/screen_lock.dart';
import 'package:test/test.dart';

import 'polling_hotkeys_test.dart' show FakeReader;

class _HidingReader extends FakeReader implements HidingKeyReader {
  @override
  int front = 1;
}

void main() {
  const keys = <String, HoldTrigger>{'one': HoldKey.f9, 'two': HoldButton.back};
  late FakeReader reader;
  late PollingHeldKeys held;
  late List<(String, HeldSign)> signs;

  void watch([ScreenLock? lock]) {
    held = PollingHeldKeys(() => reader, lock: lock);
    signs = [];
    held.changes.listen(signs.add);
    addTearDown(held.stop);
  }

  setUp(() {
    reader = FakeReader();
    watch();
  });

  Future<void> hold(Iterable<HoldTrigger> keys) async {
    reader.down
      ..clear()
      ..addAll(keys);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  test('follows each key, whatever else is held', () async {
    final results = await held.start(keys);
    expect(results.values, everyElement(isA<Watching>()));
    await hold([]);
    await hold([HoldKey.shiftLeft, HoldKey.f9]);
    await hold([HoldKey.f9, HoldButton.back]);
    await hold([HoldButton.back]);
    await hold([]);
    expect(signs, [
      ('one', HeldSign.down),
      ('two', HeldSign.down),
      ('one', HeldSign.up),
      ('two', HeldSign.up),
    ]);
  });

  test('a key that is down already has to be pressed again', () async {
    reader.down.add(HoldKey.f9);
    await held.start(keys);
    await hold([HoldKey.f9]);
    await hold([]);
    expect(signs, isEmpty);
    await hold([HoldKey.f9]);
    expect(signs, [('one', HeldSign.down)]);
  });

  test('a window that hides keys never makes it look released', () async {
    final windows = _HidingReader();
    held = PollingHeldKeys(() => windows);
    held.changes.listen(signs.add);
    addTearDown(held.stop);
    Future<void> see(int front, {required bool isDown}) async {
      windows
        ..front = front
        ..down.clear();
      if (isDown) windows.down.add(HoldKey.f9);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    await held.start(keys);
    await see(1, isDown: false);
    await see(1, isDown: true);
    // Another program that shows keys comes to the front, and then one that does not.
    await see(2, isDown: true);
    expect(signs, [('one', HeldSign.down)]);
    await see(3, isDown: false);
    expect(signs.last, ('one', HeldSign.unsure));
    // As on the lock screen.
    await see(0, isDown: false);
    expect(signs, hasLength(2));
    await see(2, isDown: false);
    expect(signs.last, ('one', HeldSign.up));

    await see(2, isDown: true);
    await see(2, isDown: false);
    expect(signs.skip(3), [('one', HeldSign.down), ('one', HeldSign.up)]);
  });

  test('starting again leaves it unsure until it goes up', () async {
    await held.start(keys);
    await hold([]);
    await hold([HoldKey.f9]);
    await held.start(keys);
    expect(signs, [('one', HeldSign.down), ('one', HeldSign.unsure)]);
    await hold([HoldKey.f9]);
    expect(signs, hasLength(2));
    await hold([]);
    expect(signs.last, ('one', HeldSign.up));
  });

  test('a system that stops answering leaves it unsure', () async {
    final lost = <void>[];
    held.lost.listen(lost.add);
    await held.start(keys);
    await hold([]);
    await hold([HoldKey.f9]);
    reader.isBroken = true;
    await hold([HoldKey.f9]);
    expect(signs.last, ('one', HeldSign.unsure));
    expect(lost, hasLength(1));
    expect(reader.isClosed, isTrue);
  });

  test('stopping while it starts leaves nothing running', () async {
    final result = held.start(keys);
    await held.stop();
    final one = (await result)['one']! as CannotWatch;
    expect(one.reason, CannotWatchReason.stopped);
    await hold([]);
    await hold([HoldKey.f9]);
    expect(signs, isEmpty);
  });

  test('a locked screen hides the keys, but not that one went up', () async {
    final folder = await Directory.systemTemp.createTemp('null9-bus');
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.unix(path: '${folder.path}/bus'),
    );
    final desktop = DBusClient(address);
    await desktop.requestName('org.freedesktop.ScreenSaver');
    addTearDown(() async {
      await held.stop();
      await desktop.close();
      await server.close();
      await folder.delete(recursive: true);
    });
    Future<void> lock({required bool locked}) => desktop.emitSignal(
      path: DBusObjectPath('/ScreenSaver'),
      interface: 'org.freedesktop.ScreenSaver',
      name: 'ActiveChanged',
      values: [DBusBoolean(locked)],
    );

    watch(ScreenLock(() => DBusClient(address)));
    await held.start(keys);
    await hold([]);
    await hold([HoldKey.f9]);
    await lock(locked: true);
    await hold([]);
    expect(signs, [('one', HeldSign.down), ('one', HeldSign.unsure)]);
    await hold([HoldKey.f9]);
    await lock(locked: false);
    await hold([HoldKey.f9]);
    expect(signs, hasLength(2), reason: 'it was down before the unlock');
    await hold([]);
    expect(signs.last, ('one', HeldSign.up));
  });
}
