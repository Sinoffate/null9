import 'package:flutter_test/flutter_test.dart';
import 'package:null9/state/stream_password.dart';

import '../fake_secret_store.dart';

void main() {
  late FakeSecretStore store;
  late StreamPassword password;

  setUp(() => password = StreamPassword(store = FakeSecretStore()));

  test('is long, random, and stays the same', () async {
    final first = await password.load();
    expect(first.text, matches(RegExp(r'^[\w-]{43}$')));
    expect(first.isKept, isTrue);
    expect(await StreamPassword(store).load(), first);
    expect(await StreamPassword(FakeSecretStore()).load(), isNot(first));
  });

  test('can be replaced', () async {
    final first = await password.load();
    final second = await password.renew();
    expect(second, isNot(first));
    expect(await password.load(), second);
  });

  test('is only for now without a key store', () async {
    store.isBroken = true;
    final first = await password.load();
    expect(first.text, hasLength(43));
    expect(first.isKept, isFalse);
    expect(await password.load(), isNot(first));
    expect((await password.renew()).isKept, isFalse);
  });
}
