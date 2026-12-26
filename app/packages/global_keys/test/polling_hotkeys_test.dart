@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/polling_hotkeys.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:global_keys/src/screen_lock.dart';
import 'package:test/test.dart';

class FakeReader implements KeyReader {
  final down = <HoldTrigger>{};
  final asked = <HoldTrigger>{};
  var isBroken = false;
  var isClosed = false;

  @override
  bool isDown(HoldTrigger trigger) {
    if (isBroken) throw StateError('broken');
    asked.add(trigger);
    return down.contains(trigger);
  }

  @override
  void close() => isClosed = true;
}

void main() {
  late FakeReader reader;
  late PollingHotkeys hotkeys;
  late List<String> presses;

  const mute = Hotkey(HoldKey.m, ctrl: true);
  const deafen = Hotkey(HoldKey.m, ctrl: true, shift: true);
  const leave = Hotkey(HoldKey.f9);

  setUp(() {
    reader = FakeReader();
    hotkeys = PollingHotkeys(() => reader);
    presses = [];
    hotkeys.presses.listen(presses.add);
    addTearDown(hotkeys.stop);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> hold(Iterable<HoldTrigger> keys) async {
    reader.down
      ..clear()
      ..addAll(keys);
    await settle();
  }

  Future<void> start() async {
    final results = await hotkeys.start({
      'mute': mute,
      'deafen': deafen,
      'leave': leave,
    });
    expect(results.keys, ['mute', 'deafen', 'leave']);
    expect(results.values, everyElement(isA<Watching>()));
    await settle();
  }

  test('acts once for each press, however long it is held', () async {
    await start();
    await hold([HoldKey.controlLeft]);
    await hold([HoldKey.controlLeft, HoldKey.m]);
    await settle();
    expect(presses, ['mute']);
    await hold([HoldKey.controlLeft]);
    await hold([HoldKey.controlLeft, HoldKey.m]);
    expect(presses, ['mute', 'mute']);
  });

  test('takes exactly the chosen keys', () async {
    await start();
    await hold([HoldKey.controlRight, HoldKey.shiftRight, HoldKey.m]);
    expect(presses, ['deafen']);
    await hold([]);
    await hold([HoldKey.m]);
    await hold([]);
    await hold([HoldKey.controlLeft, HoldKey.altLeft, HoldKey.m]);
    await hold([]);
    await hold([HoldKey.shiftLeft, HoldKey.f9]);
    expect(presses, ['deafen']);
  });

  test('letting go of Shift does not turn one press into another', () async {
    await start();
    await hold([HoldKey.controlLeft, HoldKey.shiftLeft, HoldKey.m]);
    await hold([HoldKey.controlLeft, HoldKey.m]);
    expect(presses, ['deafen']);
  });

  test('AltGr sets off nothing', () async {
    await hotkeys.start({
      'ctrl-alt': const Hotkey(HoldKey.q, ctrl: true, alt: true),
      'ctrl': const Hotkey(HoldKey.q, ctrl: true),
      'alt': const Hotkey(HoldKey.q, alt: true),
      'plain': leave,
    });
    await settle();
    // Windows reports a left Ctrl with it.
    await hold([HoldKey.controlLeft, HoldKey.altRight, HoldKey.q]);
    await hold([]);
    await hold([HoldKey.altRight, HoldKey.q, HoldKey.f9]);
    expect(presses, isEmpty);
  });

  test('a key that is down at the start has to be let go first', () async {
    reader.down.add(HoldKey.f9);
    await start();
    expect(presses, isEmpty);
    await hold([]);
    await hold([HoldKey.f9]);
    expect(presses, ['leave']);
  });

  test('asks about no other key', () async {
    await start();
    await hold([HoldKey.controlLeft, HoldKey.m]);
    expect(reader.asked, containsAll([HoldKey.m, HoldKey.f9]));
    expect(
      reader.asked.difference({
        HoldKey.m,
        HoldKey.f9,
        HoldKey.controlLeft,
        HoldKey.controlRight,
        HoldKey.shiftLeft,
        HoldKey.shiftRight,
        HoldKey.altLeft,
        HoldKey.altRight,
      }),
      isEmpty,
    );
  });

  test('does nothing after stopping', () async {
    await start();
    await hotkeys.stop();
    expect(reader.isClosed, isTrue);
    await hold([HoldKey.f9]);
    expect(presses, isEmpty);
  });

  test('with no hotkeys it reads nothing', () async {
    expect(await hotkeys.start({}), isEmpty);
    await settle();
    expect(reader.asked, isEmpty);
  });

  test('says when the system stops answering', () async {
    await start();
    final lost = expectLater(hotkeys.lost, emits(null));
    reader.isBroken = true;
    await lost;
    reader.isBroken = false;
    await hold([HoldKey.f9]);
    expect(presses, isEmpty);
  });

  test('says when the system does not answer at all', () async {
    reader.isBroken = true;
    final results = await hotkeys.start({'leave': leave});
    final result = results['leave']! as CannotWatch;
    expect(result.reason, CannotWatchReason.systemError);
  });

  test('typing on the lock screen sets off nothing', () async {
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

    final hotkeys = PollingHotkeys(
      () => reader,
      lock: ScreenLock(() => DBusClient(address)),
    );
    addTearDown(() async {
      await hotkeys.stop();
      await desktop.close();
      await server.close();
      await folder.delete(recursive: true);
    });
    hotkeys.presses.listen(presses.add);
    await hotkeys.start({'leave': leave});
    await settle();

    await lock(locked: true);
    await hold([HoldKey.f9]);
    expect(presses, isEmpty);
    await lock(locked: false);
    expect(presses, isEmpty, reason: 'it was down before the unlock');
    await hold([]);
    await hold([HoldKey.f9]);
    expect(presses, ['leave']);
  });

  test('stopping while it starts leaves nothing running', () async {
    final result = hotkeys.start({'leave': leave});
    await hotkeys.stop();
    final leaving = (await result)['leave']! as CannotWatch;
    expect(leaving.reason, CannotWatchReason.stopped);
    await settle();
    await hold([HoldKey.f9]);
    expect(presses, isEmpty);
  });
}
