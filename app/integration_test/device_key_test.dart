import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/state/device_keys.dart';
import 'package:null9/state/system_secret.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../test/fake_settings_store.dart';

const _me =
    '2f1d3b5a-0000-4000-8000-000000000001:2f1d3b5a-0000-4000-8000-000000000002';

/// Needs a key store that is unlocked. On Linux without a desktop, run this inside
/// `dbus-run-session`, after `echo -n any | gnome-keyring-daemon --unlock`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("the system's key store keeps the device key", (tester) async {
    await loadCallKeyLibrary();
    const entry = SystemKeyEntry('test_device_key');
    addTearDown(entry.delete);
    final store = SystemSecret(
      Settings(FakeSettingsStore()),
      entry,
      note: 'test_device_key.saved',
    );
    final problems = <DeviceKeyProblem>[];

    // Each time as after a restart of the app.
    Future<List<int>> key() async {
      final devices = CallDevices(
        accountId: _me.split(':').first,
        store: DeviceKeys(store)
            .of(ServerAddress.parse('voice.example.org'), _me.split(':').first),
        onProblem: problems.add,
      );
      final device = await devices.forCall(_me);
      final group = CallGroup.create(
        device: device,
        groupId: '2f1d3b5a-0000-4000-8000-000000000003',
        serverKey: List.filled(32, 0),
      );
      devices.dispose();
      return group.members().single.deviceKey;
    }

    final first = await key();
    expect(await key(), first);
    expect(problems, isEmpty);

    await entry.delete();
    final second = await key();
    expect(second, isNot(first));
    expect(problems, [DeviceKeyProblem.lost]);

    await store.clear();
    expect(await key(), isNot(second));
    expect(problems, hasLength(1));
  });
}
