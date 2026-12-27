import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/state/system_secret.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

void main() {
  late Map<String, String> system;
  late Set<String> broken;
  late List<Map<Object?, Object?>> options;
  late Settings settings;
  late SystemSecret key;

  setUp(() {
    system = {};
    broken = {};
    options = [];
    settings = Settings(FakeSettingsStore());
    key = SystemSecret.deviceKey(settings);
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            if (broken.contains(call.method)) {
              throw PlatformException(code: 'broken');
            }
            final about = call.arguments as Map;
            final name = about['key'] as String?;
            options.add(about['options'] as Map);
            switch (call.method) {
              case 'read':
                return system[name];
              case 'readAll':
                return system;
              case 'write':
                system[name!] = about['value'] as String;
              case 'delete':
                system.remove(name);
              case 'deleteAll':
                system.clear();
                broken.clear();
            }
            return null;
          },
        );
  });

  test('a key is known to have been there, also when it is lost', () async {
    expect(key.wasSaved, isFalse);
    await key.save('the key');
    expect(await key.load(), 'the key');
    system.clear();
    expect(await key.load(), isNull);
    expect(key.wasSaved, isTrue);
    await key.clear();
    expect(key.wasSaved, isFalse);
  });

  test('the normal settings hold nothing of it', () async {
    final store = FakeSettingsStore();
    await SystemSecret.deviceKey(Settings(store)).save('the key');
    await pumpEventQueue();
    expect(store.saved, contains('device_key.saved'));
    expect(store.saved, isNot(contains('the key')));
  });

  test('a store that can not be used says so and changes nothing', () async {
    await key.save('the key');
    broken = {'read', 'write', 'delete'};
    const failure = TypeMatcher<SecretStoreException>();
    await expectLater(key.load(), throwsA(failure));
    await expectLater(key.save('another'), throwsA(failure));
    await expectLater(key.clear(), throwsA(failure));
    expect(key.wasSaved, isTrue);
    expect(system.values, ['the key']);
  });

  group('signing in', () {
    Future<void> signIn() => SystemSessionStore().save(
      SavedSession(
        ServerAddress.parse('voice.example.org'),
        'token',
        FakeNull9Api.ann,
      ),
    );

    test('empties a store that is beyond repair', () async {
      await key.save('the key');
      broken = {'read', 'readAll', 'write'};
      await signIn();
      expect(system.keys, ['session']);
      // So the app can tell that the key was lost.
      expect(key.wasSaved, isTrue);
    });

    test('keeps what can still be read', () async {
      await key.save('the key');
      broken = {'write'};
      await expectLater(signIn(), throwsA(isA<SessionStoreException>()));
      expect(system.values, ['the key']);
    });
  });

  test('Android never erases what it can not read by itself', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await key.load();
    expect(options.single['resetOnError'], 'false');
    debugDefaultTargetPlatformOverride = null;
  });
}
