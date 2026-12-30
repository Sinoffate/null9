import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/media_keys.dart';

import 'fake_key_holder.dart';

/// A key that is easy to recognise: 32 times the same number.
Uint8List _key(int number) => Uint8List(32)..fillRange(0, 32, number);

class _Library {
  final keys = <(String sender, int slot), int?>{};
  final writes = <(String sender, int slot)>[];
  int? slot;
  bool isBroken = false;

  /// How long each write takes.
  Duration delay = Duration.zero;

  Future<void> write(String sender, int slot, Uint8List key) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (isBroken) throw StateError('no');
    writes.add((sender, slot));
    // Random keys are not all one number.
    keys[(sender, slot)] = key.toSet().length == 1 ? key.first : null;
  }

  Future<void> use(int slot) async => this.slot = slot;
}

void main() {
  late _Library library;
  late MediaKeys keys;
  late int failures;

  /// The slots that everything has switched to, in order.
  late List<int> used;

  /// Runs a test on a clock that only moves when told to.
  void testKeys(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        library = _Library();
        failures = 0;
        used = [];
        keys = MediaKeys(
          me: 'me',
          write: library.write,
          use: library.use,
          onFailed: () => failures++,
          onUsing: used.add,
        );
        unawaited(keys.place('you', 'you'));
        await body(tester);
        keys.clear();
        await tester.pump();
      });

  void load(int epoch) =>
      keys.load(epoch, {'me': _key(epoch + 1), 'you': _key(epoch + 101)});

  testKeys('starts sending with the first key at once', (tester) async {
    load(5);
    await tester.pump();
    expect(library.slot, 5);
    expect(library.keys, {('me', 5): 6, ('you', 5): 106});
  });

  testKeys('looks after the key for sounds as after the one for the voice', (
    tester,
  ) async {
    final both = MediaKeys(
      me: 'me',
      sound: soundKeyOf('me'),
      write: library.write,
      use: library.use,
      onFailed: () => failures++,
    );
    void loadBoth(int epoch) => both.load(epoch, {
      'me': _key(epoch + 1),
      soundKeyOf('me'): _key(epoch + 51),
    });
    loadBoth(0);
    loadBoth(1);
    await tester.pump();
    expect(library.keys, {
      ('me', 0): 1,
      ('sound:me', 0): 51,
      ('me', 1): 2,
      ('sound:me', 1): 52,
    });
    // The library starts new tracks on the slot that was written last.
    for (final name in ['me', 'sound:me']) {
      expect(library.writes.lastWhere((one) => one.$1 == name).$2, 0);
    }
    await tester.pump(const Duration(seconds: 2));
    expect(library.slot, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(library.keys[('me', 0)], isNull);
    expect(library.keys[('sound:me', 0)], isNull);
    unawaited(both.clear());
    await tester.pump();
    expect(library.keys.values, everyElement(isNull));
  });

  testKeys('looks after the key for the camera in the same way', (
    tester,
  ) async {
    final all = MediaKeys(
      me: 'me',
      sound: soundKeyOf('me'),
      camera: cameraKeyOf('me'),
      write: library.write,
      use: library.use,
      onFailed: () => failures++,
    );
    void loadAll(int epoch) => all.load(epoch, {
      'me': _key(epoch + 1),
      cameraKeyOf('me'): _key(epoch + 51),
    });
    loadAll(0);
    loadAll(1);
    await tester.pump();
    expect(library.keys, {
      ('me', 0): 1,
      ('camera:me', 0): 51,
      ('me', 1): 2,
      ('camera:me', 1): 52,
    });
    expect(library.writes.lastWhere((one) => one.$1 == 'camera:me').$2, 0);
    unawaited(all.clear());
    await tester.pump();
    expect(library.keys.values, everyElement(isNull));
  });

  test('knows whose camera a key is for', () {
    expect(personOfKey(cameraKeyOf('ann')), 'ann');
    expect(isSoundKey(cameraKeyOf('ann')), isFalse);
  });

  testKeys('sends with a new key once everyone has it', (tester) async {
    load(0);
    load(1);
    await tester.pump();
    expect(library.slot, 0);
    // The library starts new tracks on the slot that was written last.
    expect(library.writes.last, ('me', 0));
    keys.everyoneHas(1);
    await tester.pump();
    expect(library.slot, 1);
  });

  testKeys('waits at most 2 seconds, also when more keys follow', (
    tester,
  ) async {
    load(0);
    load(1);
    await tester.pump(const Duration(seconds: 1));
    load(2);
    await tester.pump(const Duration(milliseconds: 999));
    expect(library.slot, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(library.slot, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(library.slot, 2);
  });

  testKeys('overwrites old keys 10 seconds after leaving them', (tester) async {
    load(0);
    load(1);
    keys.everyoneHas(1);
    await tester.pump(const Duration(milliseconds: 9999));
    expect(library.keys[('you', 0)], 101);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(library.keys[('me', 0)], isNull);
    expect(library.keys[('you', 0)], isNull);
    expect(library.keys[('you', 1)], 102);
    expect(library.writes.last, ('me', 1));
  });

  testKeys('leaves a slot alone that already has a newer key', (tester) async {
    load(0);
    for (var epoch = 1; epoch <= 16; epoch++) {
      load(epoch);
      keys.everyoneHas(epoch);
    }
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(library.keys[('you', 0)], 117);
    expect(library.keys[('you', 1)], isNull);
  });

  testKeys('ignores a late or early word that everyone is ready', (
    tester,
  ) async {
    load(3);
    load(4);
    keys.everyoneHas(3);
    keys.everyoneHas(9);
    await tester.pump();
    expect(library.slot, 3);
  });

  testKeys('forgets every key when the group ends, and can start again', (
    tester,
  ) async {
    load(7);
    load(8);
    await tester.pump();
    keys.clear();
    await tester.pump(const Duration(seconds: 20));
    expect(library.keys.values, everyElement(isNull));
    expect(library.slot, 7);
    load(0);
    await tester.pump();
    expect(library.slot, 0);
    expect(library.keys[('you', 0)], 101);
  });

  testKeys('says so when the library refuses a key', (tester) async {
    library.isBroken = true;
    load(0);
    await tester.pump();
    expect(library.slot, isNull);
    expect(failures, 1);
    // It still overwrites what it can.
    library.isBroken = false;
    keys.clear();
    await tester.pump();
    expect(library.writes, [('me', 0), ('you', 0)]);
  });

  testKeys('says when every key is overwritten, however slow it is', (
    tester,
  ) async {
    load(0);
    await tester.pump();
    library.delay = const Duration(seconds: 1);
    var isDone = false;
    unawaited(keys.clear().then((_) => isDone = true));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(isDone, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(isDone, isTrue);
    expect(library.keys.values, everyElement(isNull));
  });

  testKeys('never sends with a new group before its key is there', (
    tester,
  ) async {
    library.delay = const Duration(seconds: 1);
    load(0);
    keys.clear();
    load(0);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      if (library.slot != null) break;
    }
    expect(library.slot, 0);
    expect(keys.slot, 0);
    expect(library.keys[('me', 0)], 1);
    library.delay = Duration.zero;
    await tester.pump(const Duration(seconds: 10));
  });

  testKeys('gives a place all the keys of the person it belongs to', (
    tester,
  ) async {
    unawaited(keys.place('r1', 'you'));
    load(3);
    load(4);
    unawaited(keys.place('r2', 'you'));
    await tester.pump();
    for (final place in ['r1', 'r2']) {
      expect(library.keys[(place, 3)], 104);
      expect(library.keys[(place, 4)], 105);
    }
    unawaited(keys.place('r3', 'stranger'));
    await tester.pump();
    expect(library.keys.keys.where((key) => key.$1 == 'r3'), isEmpty);
  });

  testKeys('replaces the keys of a place that goes to someone else', (
    tester,
  ) async {
    unawaited(keys.place('r1', 'you'));
    load(3);
    // Ben is new, so he has no key for the epoch before.
    keys.load(4, {'me': _key(5), 'you': _key(105), 'ben': _key(205)});
    await tester.pump();
    var isDone = false;
    unawaited(keys.place('r1', 'ben').then((_) => isDone = true));
    await tester.pump();
    expect(isDone, isTrue);
    expect(library.keys[('r1', 3)], isNull);
    expect(library.keys[('r1', 4)], 205);
    // Later keys of the first person no longer go there.
    keys.load(5, {'me': _key(6), 'you': _key(106)});
    await tester.pump();
    expect(library.keys.containsKey(('r1', 5)), isFalse);
  });

  testKeys('empties a place that belongs to nobody', (tester) async {
    unawaited(keys.place('r1', 'you'));
    load(3);
    load(4);
    await tester.pump();
    expect(library.keys[('r1', 3)], 104);
    unawaited(keys.place('r1', null));
    await tester.pump();
    expect(library.keys[('r1', 3)], isNull);
    expect(library.keys[('r1', 4)], isNull);
    final count = library.writes.length;
    keys.clear();
    await tester.pump();
    expect(library.writes.skip(count).map((write) => write.$1), [
      'me',
      'you',
      'me',
      'you',
    ]);
  });

  testKeys('remembers whose a place is after the group has ended', (
    tester,
  ) async {
    load(0);
    unawaited(keys.place('r1', 'you'));
    keys.clear();
    load(0);
    await tester.pump();
    expect(library.keys[('r1', 0)], 101);
  });

  testKeys('overwrites the copies it was given', (tester) async {
    final mine = _key(9);
    keys.load(0, {'me': mine});
    keys.clear();
    await tester.pump();
    expect(mine, everyElement(0));
  });

  group('lent to a program', () {
    late FakeKeyHolder part;

    /// Lends it the key called "share", whose first byte is 200 and up.
    void testLending(String name, Future<void> Function(WidgetTester) body) =>
        testKeys(name, (tester) async {
          part = FakeKeyHolder();
          await body(tester);
        });

    void loadAll(int epoch) =>
        keys.load(epoch, {'me': _key(epoch + 1), 'share': _key(epoch + 201)});

    testLending('gets its key, and then the slot to use', (tester) async {
      loadAll(5);
      await keys.lend(part, 'share');
      expect(part.said, ['key 5 206', 'use 5']);
      expect(library.keys, {('me', 5): 6});
    });

    testLending('gets the key of the sound together with the other', (
      tester,
    ) async {
      void loadBoth(int epoch) => keys.load(epoch, {
        'me': _key(epoch + 1),
        'share': _key(epoch + 201),
        'sound': _key(epoch + 101),
      });
      loadBoth(5);
      await keys.lend(part, 'share', sound: 'sound');
      loadBoth(6);
      await tester.pump(const Duration(seconds: 13));
      expect(part.said, [
        'key 5 206 106',
        'use 5',
        'key 6 207 107',
        'use 6',
        'forget 5',
      ]);
      // It is of no use to the library.
      expect(library.keys.keys, {('me', 6), ('me', 5)});
      // The next program may not send any.
      keys.takeBack(part);
      final next = FakeKeyHolder();
      await keys.lend(next, 'share');
      expect(next.said, ['key 6 207', 'use 6']);
      keys.takeBack(next);
    });

    testLending('never gets a key that was overwritten meanwhile', (
      tester,
    ) async {
      loadAll(5);
      await keys.lend(part, 'share');
      part.said.clear();
      part.isFrozen = true;
      loadAll(6);
      loadAll(7);
      await tester.pump();
      unawaited(keys.clear());
      part.thaw();
      await tester.pump();
      expect(part.said.where((one) => one.endsWith(' 0')), isEmpty);
      expect(part.said, isNot(contains('key 7 0')));
    });

    testLending('follows every change of keys', (tester) async {
      unawaited(keys.lend(part, 'share'));
      await tester.pump();
      expect(part.said, isEmpty);
      loadAll(0);
      loadAll(1);
      await tester.pump();
      expect(part.said, ['key 0 201', 'use 0', 'key 1 202']);
      keys.everyoneHas(1);
      await tester.pump();
      expect(part.said.last, 'use 1');
      await tester.pump(const Duration(seconds: 10));
      expect(part.said.last, 'forget 0');
    });

    testLending('stops at once when the group ends, and goes on in the next', (
      tester,
    ) async {
      loadAll(0);
      await keys.lend(part, 'share');
      part.said.clear();
      unawaited(keys.clear());
      expect(part.said, ['use null']);
      await tester.pump();
      expect(part.said, ['use null', 'forget 0']);
      loadAll(0);
      await tester.pump();
      expect(part.said.skip(2), ['key 0 201', 'use 0']);
    });

    testLending('never goes on after the group ended during a change', (
      tester,
    ) async {
      loadAll(0);
      await keys.lend(part, 'share');
      library.delay = const Duration(seconds: 1);
      loadAll(1);
      keys.everyoneHas(1);
      await tester.pump(const Duration(milliseconds: 500));
      unawaited(keys.clear());
      await tester.pump(const Duration(seconds: 20));
      expect(part.said.where((one) => one.startsWith('use')), [
        'use 0',
        'use null',
      ]);
    });

    testLending('can pause, and goes on with the newest key', (tester) async {
      loadAll(0);
      await keys.lend(part, 'share');
      part.said.clear();
      keys.isLendingPaused = true;
      expect(part.said, ['use null']);
      loadAll(1);
      keys.everyoneHas(1);
      await tester.pump();
      expect(part.said, ['use null', 'key 1 202']);
      keys.isLendingPaused = false;
      await tester.pump();
      expect(part.said.last, 'use 1');
    });

    testLending('starts paused if it has to', (tester) async {
      keys.isLendingPaused = true;
      loadAll(0);
      await keys.lend(part, 'share');
      expect(part.said, ['key 0 201']);
      keys.isLendingPaused = false;
      await tester.pump();
      expect(part.said.last, 'use 0');
    });

    testLending('stays silent when the group ends during a pause', (
      tester,
    ) async {
      loadAll(0);
      await keys.lend(part, 'share');
      keys.isLendingPaused = true;
      unawaited(keys.clear());
      keys.isLendingPaused = false;
      await tester.pump();
      expect(part.said.where((one) => one == 'use 0'), hasLength(1));
    });

    testLending('says that a key is in use once the program confirmed it', (
      tester,
    ) async {
      loadAll(0);
      await keys.lend(part, 'share');
      used.clear();
      loadAll(1);
      await tester.pump();
      part.isFrozen = true;
      keys.everyoneHas(1);
      await tester.pump();
      expect(library.slot, 1);
      expect(used, isEmpty);
      part.thaw();
      await tester.pump();
      expect(used, [1]);
    });

    testLending('says when it has stopped', (tester) async {
      loadAll(0);
      await keys.lend(part, 'share');
      part.isFrozen = true;
      unawaited(keys.clear());
      var hasStopped = false;
      unawaited(keys.lendingStopped!.then((_) => hasStopped = true));
      await tester.pump();
      expect(hasStopped, isFalse);
      part.thaw();
      await tester.pump();
      expect(hasStopped, isTrue);
    });

    testLending('goes to one program at a time', (tester) async {
      loadAll(0);
      await keys.lend(part, 'share');
      expect(() => keys.lend(FakeKeyHolder(), 'share'), throwsStateError);
      keys.takeBack(part);
      unawaited(keys.clear());
      expect(keys.lendingStopped, isNull);
      expect(part.said, ['key 0 201', 'use 0']);
      await keys.lend(FakeKeyHolder(), 'share');
    });
  });
}
