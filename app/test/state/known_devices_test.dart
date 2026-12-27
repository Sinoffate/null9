import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/state/known_devices.dart';

import '../fake_secret_store.dart';

void main() {
  late FakeSecretStore store;
  late DateTime today;
  late Map<String, List<String>> names;
  late List<KnownDevicesProblem> problems;
  final server = ServerAddress.parse('voice.example.org');
  const ann = Account(id: 'ann', username: 'ann', displayName: 'Ann');
  const zoe = Account(id: 'zoe', username: 'zoe', displayName: 'Zoe');

  /// As the app does each time it starts.
  Future<KnownDevices> start([Account account = ann]) async {
    final known = KnownDevices(
      store,
      now: () => today,
      // The real one needs the call key library.
      shapesOf: (name) => {name.toLowerCase()},
    )..listen(namesOf: (id) => names[id] ?? const [], onProblem: problems.add);
    await known.open(server, account);
    return known;
  }

  Future<void> verifyBen(KnownDevices known) => known.verify(
    userId: 'ben',
    deviceKey: 'b1',
    name: 'Ben',
    username: 'ben.ito',
  );

  setUp(() {
    store = FakeSecretStore();
    today = DateTime(2026, 12, 26, 23, 59);
    names = {
      'ben': ['Ben', 'ben.ito'],
      'eve': ['Eve', 'eve'],
    };
    problems = [];
  });
  tearDown(() => expect(problems, isEmpty));

  group('a device', () {
    test('is verified by its key and its person together', () async {
      final known = await start();
      expect(known.trustOf('ben', 'b1'), DeviceTrust.notVerified);
      await verifyBen(known);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
      expect(known.trustOf('eve', 'b1'), DeviceTrust.wrongPerson);
      expect(known.trustOf('ben', 'b2'), DeviceTrust.otherDevice);
      expect(known.trustOf('eve', 'e1'), DeviceTrust.notVerified);
    });

    test('stays verified after the app starts again', () async {
      await verifyBen(await start());
      final known = await start();
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
      final device = known.verified.single;
      expect(device.name, 'Ben');
      expect(device.username, 'ben.ito');
      expect(device.day, DateTime.utc(2026, 12, 26));
    });

    test('is suspect when it has the name of someone verified', () async {
      final known = await start();
      await verifyBen(known);
      // The name that Ben had, though the server calls Ben something else now.
      names = {
        'ben': ['Robert', 'robert'],
        'eve': ['BEN', 'eve'],
      };
      expect(known.trustOf('eve', 'e1'), DeviceTrust.sameName);
      names['eve'] = ['Eve', 'Ben.Ito'];
      expect(known.trustOf('eve', 'e1'), DeviceTrust.sameName);
      // The name that Ben has now.
      names['eve'] = ['robert', 'eve'];
      expect(known.trustOf('eve', 'e1'), DeviceTrust.sameName);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
    });

    test('is verified under any name, if its person was', () async {
      final known = await start();
      await verifyBen(known);
      await known.verify(
        userId: 'eve',
        deviceKey: 'e1',
        name: 'Eve',
        username: 'eve',
      );
      names['eve'] = ['Ben', 'eve'];
      expect(known.trustOf('eve', 'e1'), DeviceTrust.verified);
      expect(known.verifiedAs('eve', 'e1')!.name, 'Eve');
    });

    test('is new once its person was seen with another', () async {
      final known = await start();
      await known.saw({('ben', 'b1'), ('eve', 'e1')});
      final later = await start();
      expect(later.trustOf('ben', 'b1'), DeviceTrust.notVerified);
      expect(later.trustOf('ben', 'b2'), DeviceTrust.newDevice);
      expect(later.trustOf('tess', 'b1'), DeviceTrust.notVerified);
    });

    test('is noticed when it comes back after it was removed', () async {
      final known = await start();
      await verifyBen(known);
      await known.remove(known.verified.single);
      final later = await start();
      expect(later.verified, isEmpty);
      expect(later.trustOf('ben', 'b1'), DeviceTrust.removed);
      expect(later.trustOf('eve', 'b1'), DeviceTrust.removed);
      await verifyBen(later);
      expect(later.trustOf('ben', 'b1'), DeviceTrust.verified);
    });
  });

  test('a warning can name who was verified', () async {
    final known = await start();
    await verifyBen(known);
    today = DateTime(2026, 12, 30);
    await known.verify(
      userId: 'ben',
      deviceKey: 'b2',
      name: 'Ben',
      username: 'ben.ito',
    );
    names['eve'] = ['Ben', 'eve'];
    expect(known.trustOf('eve', 'e1'), DeviceTrust.sameName);
    expect(known.mixedUpWith('eve', 'e1')!.username, 'ben.ito');
    expect(known.mixedUpWith('eve', 'b1')!.userId, 'ben');
    // The last one of several.
    expect(known.mixedUpWith('ben', 'b3')!.day, DateTime.utc(2026, 12, 30));
    expect(known.mixedUpWith('ben', 'b1'), isNull);
    expect(known.mixedUpWith('tess', 't1'), isNull);
  });

  test('a key that is verified for one person is never so for two', () async {
    final known = await start();
    await verifyBen(known);
    await known.verify(
      userId: 'eve',
      deviceKey: 'b1',
      name: 'Eve',
      username: 'eve',
    );
    expect(known.trustOf('eve', 'b1'), DeviceTrust.wrongPerson);
    expect(known.verified, hasLength(1));
  });

  group('seen devices', () {
    test('are forgotten after 90 days', () async {
      await (await start()).saw({('ben', 'b1'), ('eve', 'e1')});
      today = DateTime(2027, 3, 26, 23, 59);
      await (await start()).saw({('ben', 'b1')});
      expect((await start()).trustOf('eve', 'e2'), DeviceTrust.newDevice);
      today = DateTime(2027, 3, 27);
      final known = await start();
      expect(known.trustOf('eve', 'e2'), DeviceTrust.notVerified);
      expect(known.trustOf('ben', 'b2'), DeviceTrust.newDevice);
    });

    test('are the newest 1,000 only, and push out nobody verified', () async {
      final known = await start();
      await verifyBen(known);
      await known.saw({('tess', 't1'), ('orrin', 'o1')});
      await known.saw({('tess', 't1')});
      await known.saw({for (var i = 0; i < 999; i++) ('x$i', 'k$i')});
      expect(known.trustOf('orrin', 'o2'), DeviceTrust.notVerified);
      expect(known.trustOf('tess', 't2'), DeviceTrust.newDevice);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
    });

    test('are saved once for each call', () async {
      final known = await start();
      store.log.clear();
      await known.saw({('ben', 'b1'), ('eve', 'e1')});
      await known.saw({});
      expect(store.log, ['save']);
    });
  });

  group('the list', () {
    test('of one account is never shown to another, which is asked', () async {
      await verifyBen(await start());
      final known = await start(zoe);
      expect(known.verified, isEmpty);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.notVerified);
      expect(known.leftBehind.single.username, 'ann');
      expect(known.leftBehind.single.verifiedCount, 1);

      await known.keepLeftBehind(known.leftBehind.single);
      expect(known.leftBehind, isEmpty);
      expect(known.kept.single.username, 'ann');
      expect((await start(zoe)).leftBehind, isEmpty);
      final again = await start();
      expect(again.trustOf('ben', 'b1'), DeviceTrust.verified);
      // Kept once is not kept for ever.
      expect((await start(zoe)).leftBehind, hasLength(1));
    });

    test('of another account can be deleted, also once it is kept', () async {
      await verifyBen(await start());
      var known = await start(zoe);
      await known.keepLeftBehind(known.leftBehind.single);
      await known.deleteLeftBehind(known.kept.single);
      expect(known.kept, isEmpty);

      await verifyBen(await start());
      known = await start(zoe);
      await known.deleteLeftBehind(known.leftBehind.single);
      expect(known.leftBehind, isEmpty);
      expect((await start()).verified, isEmpty);
    });

    test('is not mixed up when the server changes the account', () async {
      final known = await start();
      await verifyBen(known);
      await known.open(server, zoe);
      expect(known.verified, isEmpty);
      expect(known.leftBehind, hasLength(1));
    });

    test('of one server is not used on another', () async {
      final known = await start();
      await verifyBen(known);
      await known.open(ServerAddress.parse('other.example.org'), ann);
      expect(known.verified, isEmpty);
    });

    test('goes when it is deleted, and others stay', () async {
      await verifyBen(await start());
      final known = await start(zoe);
      await verifyBen(known);
      expect(await known.delete(), isTrue);
      expect((await start(zoe)).verified, isEmpty);
      final last = await start();
      expect(last.verified, hasLength(1));
      expect(await last.delete(), isTrue);
      expect(store.saved, isNull);
      expect(store.wasSaved, isFalse);
    });

    test('stays deleted when an older change is still being saved', () async {
      final known = await start();
      store.hold = Completer();
      unawaited(verifyBen(known));
      await pumpEventQueue();
      final deleting = known.delete();
      store.hold!.complete();
      expect(await deleting, isTrue);
      expect(store.saved, isNull);
    });
  });

  group('a key store that', () {
    tearDown(() => problems.clear());

    test('lost the list makes the app say so once', () async {
      for (final lost in [null, 'not json', '{"lists": [{"server": 1}]}']) {
        await verifyBen(await start());
        store.saved = lost;
        expect((await start()).verified, isEmpty);
        expect(problems, [KnownDevicesProblem.lost], reason: '$lost');
        await start();
        expect(problems, hasLength(1));
        problems.clear();
      }
    });

    test('never had one is no problem', () async {
      expect((await start()).isReadable, isTrue);
      expect(problems, isEmpty);
    });

    test('is locked keeps what it has', () async {
      await verifyBen(await start());
      final before = store.saved;
      store.isBroken = true;
      final known = await start(zoe);
      expect(problems, [KnownDevicesProblem.unreadable]);
      expect(known.isReadable, isFalse);
      // Even when it opens later, because the lists in it were never read.
      store.isBroken = false;
      await verifyBen(known);
      await known.saw({('eve', 'e1')});
      expect(store.saved, before);
      expect(problems.last, KnownDevicesProblem.notKept);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
    });

    test('refuses to save makes the app say so', () async {
      final known = await start();
      store.isBroken = true;
      await known.saw({('eve', 'e1')});
      expect(problems, isEmpty);
      await verifyBen(known);
      expect(problems, [KnownDevicesProblem.notKept]);
      expect(known.trustOf('ben', 'b1'), DeviceTrust.verified);
      expect(await known.delete(), isTrue);
    });

    test('refuses to delete is not taken for one that did', () async {
      await verifyBen(await start());
      store.isBroken = true;
      final known = await start();
      expect(await known.delete(), isFalse);
      store.isBroken = false;
      expect(await known.delete(), isTrue);
      expect(store.saved, isNull);
    });

    test('refuses to delete leaves the list as it was', () async {
      final known = await start();
      await verifyBen(known);
      store.isBroken = true;
      expect(await known.delete(), isFalse);
      expect(known.verified, hasLength(1));
      store.isBroken = false;
      expect(await known.delete(), isTrue);
      expect(known.verified, isEmpty);
    });

    test('has a problem that the settings can show until it is over', () async {
      final known = await start();
      expect(known.problem, isNull);
      expect(known.isOpen, isTrue);
      store.isBroken = true;
      await verifyBen(known);
      expect(known.problem, KnownDevicesProblem.notKept);
      store.isBroken = false;
      await known.saw({('eve', 'e1')});
      expect(known.problem, isNull);
      store.isBroken = true;
      final next = await start();
      expect(next.problem, KnownDevicesProblem.unreadable);
      problems.clear();
    });
  });

  test('waits for a key store that is still being unlocked', () async {
    await verifyBen(await start());
    store.holdLoad = Completer();
    final known = KnownDevices(store, now: () => today, shapesOf: (n) => {n});
    final opening = known.open(server, ann);
    final change = known.verify(
      userId: 'eve',
      deviceKey: 'e1',
      name: 'Eve',
      username: 'eve',
    );
    final seen = known.saw({('tess', 't1')});
    store.holdLoad!.complete();
    await (opening, change, seen).wait;
    store.holdLoad = null;
    final later = await start();
    expect(later.verified.map((one) => one.userId), ['ben', 'eve']);
    expect(later.trustOf('tess', 't2'), DeviceTrust.newDevice);
  });

  test('a change for one account never ends up with another', () async {
    final known = await start();
    final change = verifyBen(known);
    await known.open(server, zoe);
    await change;
    expect(known.verified, isEmpty);
  });

  test('tells the screens about each change', () async {
    final known = await start();
    var changes = 0;
    known.addListener(() => changes++);
    await verifyBen(known);
    expect(changes, 1);
    await known.remove(known.verified.single);
    expect(changes, 2);
  });
}
