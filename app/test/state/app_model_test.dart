import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_voice.dart';

void main() {
  late FakeNull9Api api;
  late FakeSessionStore store;
  late AppModel app;
  final address = ServerAddress.parse('voice.example.org');

  setUp(() {
    api = FakeNull9Api();
    store = FakeSessionStore();
    app = AppModel(
      store: store,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => FakeLive().connect(),
    );
    addTearDown(() => app.dispose());
  });

  test('asks to sign in the first time', () async {
    await app.start();
    expect(app.isStarting, isFalse);
    expect(app.session, isNull);
  });

  test('signs in and remembers it', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session!.account.displayName, 'Ann');
    expect(api.token, 'token-of-ann');
    expect(store.saved!.token, 'token-of-ann');
    expect(store.saved!.address, address);
  });

  test('registers with an invite', () async {
    await app.start();
    await app.register(
      Invitation(address, 'c0de'),
      username: 'ann',
      password: 'long enough',
      displayName: 'Ann B',
    );
    expect(api.log, contains('register ann as Ann B with c0de'));
    expect(app.session, isNotNull);
  });

  test('opens a remembered session without asking', () async {
    store.saved = SavedSession(address, 'old-token', FakeNull9Api.ann);
    await app.start();
    expect(api.token, 'old-token');
    expect(app.session, isNotNull);
  });

  test('stays signed out when signing in fails', () async {
    await app.start();
    api.failure = ApiException.offline;
    await expectLater(
      app.signIn(address, username: 'ann', password: 'long enough'),
      throwsA(ApiException.offline),
    );
    expect(app.session, isNull);
    expect(store.saved, isNull);
  });

  test('signs out here even when the server is away', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    api.failure = ApiException.offline;
    await app.signOut();
    expect(app.session, isNull);
    expect(store.saved, isNull);
    expect(api.log.last, 'close');
  });

  test('says so when signing out leaves a working session behind', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    api.failure = ApiException.offline;
    store.isBroken = true;
    await app.signOut();
    expect(app.session, isNull);
    expect(app.notice, contains('could not be erased'));
  });

  test('signs out quietly when the server ended the session', () async {
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    store.isBroken = true;
    await app.signOut();
    expect(app.notice, isNull);
  });

  test('says why when the session has ended', () async {
    store.saved = SavedSession(address, 'old-token', FakeNull9Api.ann);
    api.failure = const ApiException(ApiProblem.signedOut, 'Signed out.');
    await app.start();
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(app.notice, contains('signed out'));
    expect(store.saved, isNull);
  });

  test('works without a key store, and says so', () async {
    store.isBroken = true;
    await app.start();
    await app.signIn(address, username: 'ann', password: 'long enough');
    expect(app.session, isNotNull);
    expect(app.notice, contains('sign in again'));
  });
}
