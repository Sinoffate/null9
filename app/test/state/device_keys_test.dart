import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/state/device_keys.dart';

class _Store implements DeviceKeyStore {
  String? saved;
  bool isLocked = false;

  @override
  bool wasSaved = false;

  void _open() {
    if (isLocked) throw const DeviceKeyStoreException();
  }

  @override
  Future<String?> load() async {
    _open();
    return saved;
  }

  @override
  Future<void> save(String key) async {
    _open();
    saved = key;
    wasSaved = true;
  }

  @override
  Future<void> clear() async {
    _open();
    saved = null;
    wasSaved = false;
  }
}

void main() {
  final here = ServerAddress.parse('voice.example.org');
  final there = ServerAddress.parse('other.example.org');
  const failure = TypeMatcher<DeviceKeyStoreException>();
  late _Store store;
  setUp(() => store = _Store());

  /// As after a restart of the app.
  DeviceKeyStore of(ServerAddress server, String account) =>
      DeviceKeys(store).of(server, account);

  test('each account on each server has a key of its own', () async {
    await of(here, 'ann').save('1');
    await of(here, 'ben').save('2');
    await of(there, 'ann').save('3');
    expect(await of(here, 'ann').load(), '1');
    expect(await of(here, 'ben').load(), '2');
    expect(await of(there, 'ann').load(), '3');
    expect(await of(there, 'ben').load(), isNull);

    await of(here, 'ann').clear();
    expect(await of(here, 'ann').load(), isNull);
    expect(await of(here, 'ben').load(), '2');
    await of(here, 'ben').clear();
    await of(there, 'ann').clear();
    expect(store.saved, isNull);
    expect(store.wasSaved, isFalse);
  });

  test('two changes at once both count', () async {
    final keys = DeviceKeys(store);
    await Future.wait([
      keys.of(here, 'ann').save('1'),
      keys.of(here, 'ben').save('2'),
      keys.of(here, 'ann').clear(),
    ]);
    expect(await of(here, 'ann').load(), isNull);
    expect(await of(here, 'ben').load(), '2');
  });

  test('a key counts as lost only when the store lost all of them', () async {
    await of(here, 'ann').save('1');
    final bens = of(here, 'ben');
    expect(await bens.load(), isNull);
    expect(bens.wasSaved, isFalse);

    for (final lost in [null, '', '{}', '{"keys":[{"server":"here"}]}']) {
      store.saved = lost;
      final anns = of(here, 'ann');
      expect(await anns.load(), isNull);
      expect(anns.wasSaved, isTrue, reason: '$lost');
    }
    final anns = of(here, 'ann');
    await anns.save('2');
    expect(anns.wasSaved, isFalse);
    expect(await anns.load(), '2');
  });

  test('erasing a damaged store leaves nothing in it', () async {
    await of(here, 'ann').save('1');
    store.saved = 'damaged';
    await of(here, 'ann').clear();
    expect(store.saved, isNull);
    expect(store.wasSaved, isFalse);
  });

  test('a store that is locked says so and changes nothing', () async {
    store.isLocked = true;
    // Nothing was ever saved, so nothing can be left.
    await of(here, 'ann').clear();
    store.isLocked = false;
    await of(here, 'ann').save('1');
    store.isLocked = true;
    await expectLater(of(here, 'ann').load(), throwsA(failure));
    await expectLater(of(here, 'ben').save('2'), throwsA(failure));
    await expectLater(of(here, 'ann').clear(), throwsA(failure));
    store.isLocked = false;
    expect(await of(here, 'ann').load(), '1');
  });
}
