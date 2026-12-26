import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/session_store.dart';

import '../fake_null9_api.dart';

void main() {
  test('a saved session reads back the same', () {
    final saved = SavedSession(
      ServerAddress.parse('voice.example.org'),
      'secret',
      FakeNull9Api.ann,
    );
    final read = SavedSession.decode(saved.encode())!;
    expect(read.address, saved.address);
    expect(read.token, 'secret');
    expect(read.account.id, 'ann');
    expect(read.account.isAdmin, isTrue);
  });

  test('anything else counts as not signed in', () {
    for (final text in ['', '{}', '[]', '{"address":"ftp://x"}']) {
      expect(SavedSession.decode(text), isNull, reason: text);
    }
  });

  test('never shows the token when printed', () {
    final saved = SavedSession(
      ServerAddress.parse('voice.example.org'),
      'secret',
      FakeNull9Api.ann,
    );
    expect('$saved', isNot(contains('secret')));
  });
}
