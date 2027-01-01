import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/direct/message_file.dart';
import 'package:null9/state/device_keys.dart';

import '../fake_secret_store.dart';
import 'synced_app.dart';

void main() {
  setUpAll(loadLibrary);

  final server = ServerAddress.parse('https://null9.example');
  late Directory folder;
  late FakeSecretStore secrets;
  late DeviceKeys keys;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('null9-storage');
    addTearDown(() => folder.deleteSync(recursive: true));
    secrets = FakeSecretStore();
    keys = DeviceKeys(secrets);
  });

  MessageFile fileOf(String accountId) => MessageFile(
    server,
    accountId,
    keys.of(server, accountId),
    folder: () async => folder,
  );
  CallDevice deviceOf(String accountId) =>
      CallDevice(identity: '$accountId:44444444-4444-4444-8444-444444444444');
  List<File> files() => [
    for (final one in folder.listSync(recursive: true))
      if (one is File) one,
  ];

  test('each account has a file and a key of its own', () async {
    final device = deviceOf(ann.id);
    final (store, loss) = await fileOf(ann.id).open(device);
    expect(loss, isNull);
    await store.setNote(name: 'a', text: 'Ann alone');
    store.dispose();
    final (other, _) = await fileOf(tess.id).open(deviceOf(tess.id));
    other.dispose();
    expect(files().where((one) => one.path.endsWith('.db')), hasLength(2));

    expect(await fileOf(ann.id).erase(), isTrue);
    expect(files().where((one) => one.path.endsWith('.db')), hasLength(1));
    expect(await keys.of(server, ann.id).load(), isNull);
    expect(await keys.of(server, tess.id).load(), isNotNull);
  });

  test('nothing beside the file opens it', () async {
    final (store, _) = await fileOf(ann.id).open(deviceOf(ann.id));
    await store.setNote(name: 'a', text: 'Ann alone');
    store.dispose();
    for (final one in files()) {
      final bytes = String.fromCharCodes(one.readAsBytesSync());
      expect(bytes, isNot(contains('Ann alone')));
      expect(bytes, isNot(contains('SQLite')));
      expect(one.path, isNot(contains(ann.id)));
    }
    expect(files().where((one) => one.path.contains('key')), isEmpty);
  });

  test('a lost key starts an empty file, and says so', () async {
    final device = deviceOf(ann.id);
    final (store, _) = await fileOf(ann.id).open(device);
    await store.setNote(name: 'a', text: 'gone');
    store.dispose();
    secrets.saved = null;
    keys = DeviceKeys(secrets);
    final (again, loss) = await fileOf(ann.id).open(device);
    expect(loss, HistoryLoss.keyLost);
    expect(await again.note(name: 'a'), isNull);
    again.dispose();
  });

  test('a damaged file is put aside until the person signs out', () async {
    final device = deviceOf(ann.id);
    final (store, _) = await fileOf(ann.id).open(device);
    store.dispose();
    final file = files().firstWhere((one) => one.path.endsWith('.db'));
    file.writeAsBytesSync(List.filled(8192, 7));
    final (again, loss) = await fileOf(ann.id).open(device);
    expect(loss, HistoryLoss.damaged);
    again.dispose();
    expect(files().where((one) => one.path.endsWith('.damaged')), hasLength(1));
    expect(await fileOf(ann.id).erase(), isTrue);
    expect(files(), isEmpty);
  });

  test('a locked key store changes nothing', () async {
    final device = deviceOf(ann.id);
    final (store, _) = await fileOf(ann.id).open(device);
    store.dispose();
    secrets.isBroken = true;
    await expectLater(fileOf(ann.id).open(device), throwsA(anything));
    expect(files(), isNotEmpty);
    // The key could not be deleted, but what it opens is gone.
    expect(await fileOf(ann.id).erase(), isFalse);
    expect(files(), isEmpty);
  });

  test(
    'the sign-in is known without the server, for its own token only',
    () async {
      final file = fileOf(ann.id);
      await file.keepSession('a token', 'the session');
      expect(await file.session('a token'), 'the session');
      expect(await file.session('another token'), isNull);
      expect(secrets.saved, isNot(contains('a token')));
    },
  );
}
