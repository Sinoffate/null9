import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/direct/direct_storage.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:path/path.dart' as path;

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import 'fake_direct_server.dart';
import 'synced_app.dart';

/// The whole app with stored private messages, as `main.dart` puts it together. Nothing here
/// loads the library before the app does, because there may be no call before.
void main() {
  final address = ServerAddress.parse('https://null9.example');
  late Directory folder;
  late FakeSecretStore messageKeys;
  late FakeSecretStore deviceKeys;
  late Settings settings;
  late FakeDirectServer server;
  late ServerDevice device;
  Future<void>? library;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('null9-app');
    addTearDown(() => folder.deleteSync(recursive: true));
    messageKeys = FakeSecretStore();
    deviceKeys = FakeSecretStore();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesNext = true;
    server = FakeDirectServer();
    device = server.add(ann.id, name: 'This one');
  });

  Future<AppModel> start() async {
    final storage = DirectStorage(
      messageKeys,
      folder: () async => folder,
      loadLibrary: () => library ??= loadLibrary(),
    );
    final live = FakeLive();
    final app = AppModel(
      store: FakeSessionStore()..saved = SavedSession(address, 'token', ann),
      deviceKey: deviceKeys,
      knownDevices: KnownDevices(FakeSecretStore()),
      settings: settings,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => DeviceApi(server, device)..account = ann,
      makeDirect: storage.open,
      eraseDirect: storage.erase,
      connectLive: (_, _) => live.connect(),
    );
    addTearDown(app.dispose);
    await app.start();
    await until(() => live.sockets.isNotEmpty, 'it connects');
    live.ready();
    return app;
  }

  /// By name, because the systems write a path in their own ways.
  List<String> files() => [
    for (final one in folder.listSync(recursive: true))
      if (one is File) path.basename(one.path),
  ];

  // First, while the library is not loaded.
  test('signing out deletes messages that this start never opened', () async {
    settings.triesNext = false;
    final name = sha256.convert(utf8.encode(jsonEncode(['$address', ann.id])));
    for (final end in ['.db', '.db-journal', '.db.damaged']) {
      File('${folder.path}/direct/$name$end').createSync(recursive: true);
    }
    File('${folder.path}/direct/other.db').createSync();
    final app = await start();
    expect(app.session!.direct, isNull);
    await app.signOut();
    expect(app.notice, isNull);
    expect(files(), ['other.db']);
    expect(library, isNull);
  });

  test(
    'messages are there after a restart, and gone after signing out',
    () async {
      var app = await start();
      final direct = app.session!.direct!;
      await until(() => direct.access == DirectAccess.ready, 'it is ready');
      expect(files(), isNotEmpty);
      expect(messageKeys.saved, isNotNull);
      await app.session!.closeDirect(erases: false);

      app = await start();
      final again = app.session!.direct!;
      await until(
        () => again.access == DirectAccess.ready,
        'it is ready again',
      );
      await app.signOut();
      expect(app.notice, isNull);
      expect(files(), isEmpty);
      expect(messageKeys.saved, isNull);
    },
  );

  test('without a key store for the device there are none', () async {
    final app = AppModel(
      store: FakeSessionStore()..saved = SavedSession(address, 'token', ann),
      settings: settings,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => DeviceApi(server, device)..account = ann,
      makeDirect: DirectStorage(messageKeys).open,
      connectLive: (_, _) => FakeLive().connect(),
    );
    addTearDown(app.dispose);
    await app.start();
    expect(app.session!.direct, isNull);
  });
}
