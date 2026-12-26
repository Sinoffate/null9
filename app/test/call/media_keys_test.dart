import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/media_keys.dart';

/// A key that is easy to recognise: 32 times the same number.
Uint8List _key(int number) => Uint8List(32)..fillRange(0, 32, number);

class _Library {
  final keys = <(String sender, int slot), int?>{};
  final writes = <(String sender, int slot)>[];
  int? slot;
  bool isBroken = false;

  Future<void> write(String sender, int slot, Uint8List key) async {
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

  /// Runs a test on a clock that only moves when told to.
  void testKeys(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        library = _Library();
        failures = 0;
        keys = MediaKeys(
          me: 'me',
          write: library.write,
          use: library.use,
          onFailed: () => failures++,
        );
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

  testKeys('overwrites the copies it was given', (tester) async {
    final mine = _key(9);
    keys.load(0, {'me': mine});
    keys.clear();
    await tester.pump();
    expect(mine, everyElement(0));
  });
}
