// The library's own rules are tested in call-keys/. This tests that Dart can use it.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/frb_generated.dart';
import 'package:null9/call/keys/whispers.dart';

const _me =
    '2f1d3b5a-0000-4000-8000-000000000001:2f1d3b5a-0000-4000-8000-000000000002';
const _groupId = '2f1d3b5a-0000-4000-8000-000000000003';

void main() {
  test('opens only the library that came with the app', () {
    expect(
      libraryPath('linux', '/opt/null9/null9'),
      '/opt/null9/lib/libnull9_call_keys_bridge.so',
    );
    expect(
      libraryPath('windows', r'C:\Apps\Null9\null9.exe'),
      r'C:\Apps\Null9\null9_call_keys_bridge.dll',
    );
    expect(
      libraryPath('android', '/system/bin/app_process64'),
      'libnull9_call_keys_bridge.so',
    );
  });

  group('the library', () {
    // `flutter test` builds it, but puts it somewhere else than an app does.
    setUpAll(
      () => RustLib.init(
        externalLibrary: ExternalLibrary.open(
          'build/native_assets/linux/libnull9_call_keys_bridge.so',
        ),
      ),
    );

    CallGroup create() => CallGroup.create(
      device: CallDevice(identity: _me),
      groupId: _groupId,
      serverKey: Uint8List(32),
    );

    test('a device has the same key in its next call', () {
      List<int> keyOf(CallDevice device, String identity) => CallGroup.create(
        device: device,
        groupId: _groupId,
        serverKey: Uint8List(32),
      ).members().single.deviceKey;

      final devices = CallDevices();
      final first = devices.forCall(_me);
      final key = keyOf(first, _me);
      first.dispose();
      expect(keyOf(devices.forCall(_me), _me), key);
      // Another server can give out the same name.
      expect(keyOf(CallDevices().forCall(_me), _me), isNot(key));
      // Another account, or the same one after signing in again.
      final other = _me.replaceFirst(
        RegExp('.\$'),
        _me.endsWith('0') ? '1' : '0',
      );
      expect(keyOf(devices.forCall(other), other), isNot(key));

      final last = devices.forCall(_me);
      devices.dispose();
      expect(keyOf(last, _me), key);
      expect(keyOf(devices.forCall(_me), _me), isNot(key));
    });

    test('a saved device comes back with its key', () {
      List<int> keyOf(CallDevice device) => CallGroup.create(
        device: device,
        groupId: _groupId,
        serverKey: Uint8List(32),
      ).members().single.deviceKey;

      final before = CallDevice(identity: _me);
      final saved = before.save();
      final after = CallDevice.load(identity: _me, saved: saved);
      expect(keyOf(after), keyOf(before));
      expect(
        () => CallDevice.load(identity: _me, saved: saved.sublist(1)),
        throwsA(CallKeyError.unusable),
      );
    });

    test('there is no person code with oneself or someone outside', () {
      // Only the server can add someone, so this has nobody to compare with.
      final group = create();
      final other = _me.replaceFirst('1:', '9:');
      for (final one in [_me, other, 'someone']) {
        expect(
          () => group.personCode(other: one),
          throwsA(CallKeyError.unusable),
        );
      }
    });

    test('starts a call and changes its keys', () {
      final group = create();
      expect(group.takeGroupInfo(), isNotEmpty);
      expect(group.members().single.identity, _me);
      expect(group.callCode(), hasLength(6));
      final key = group.mediaKey(sender: _me);
      expect(key, hasLength(32));
      final shareKey = group.shareKey(sender: _me);
      expect(shareKey, hasLength(32));
      expect(shareKey, isNot(key));

      final sent = group.commit();
      expect(sent.welcome, isNull);
      expect(
        group.receiveCommit(epoch: 0, commit: sent.commit),
        CommitResult.newEpoch,
      );
      expect(group.epoch(), 1);
      expect(group.mediaKey(sender: _me), isNot(key));
      expect(group.shareKey(sender: _me), isNot(shareKey));
    });

    test('starts a whisper, which has other keys than a call', () {
      final group = SpeakerGroup.create(
        device: CallDevice(identity: _me),
        groupId: _groupId,
        serverKey: Uint8List(32),
        channelId: _groupId,
      );
      expect(group.takeGroupInfo(), isNotEmpty);
      expect(group.members().single.identity, _me);
      expect(group.code(), hasLength(6));
      final key = group.mediaKey();
      expect(key, hasLength(32));

      final other = _me.replaceFirst('1:', '9:');
      final package = CallDevice(identity: other).keyPackage();
      final offer = group.offer(device: other, keyPackage: package);
      expect(offer.deviceKey, hasLength(32));
      group.letIn(reference: offer.reference);
      group.withdraw(device: other);
      expect(
        () => group.letIn(reference: offer.reference),
        throwsA(CallKeyError.unusable),
      );
      expect(
        () => group.offer(device: _me, keyPackage: package),
        throwsA(CallKeyError.brokenRule),
      );

      final sent = group.commit();
      expect(
        group.receiveCommit(epoch: 0, commit: sent.commit),
        CommitResult.newEpoch,
      );
      expect(group.mediaKey(), isNot(key));
      group.stop();
      expect(group.mediaKey, throwsA(CallKeyError.unusable));
    });

    test('says why something is refused', () {
      final group = create();
      expect(
        () => group.receiveCommit(epoch: 0, commit: [1, 2, 3]),
        throwsA(CallKeyError.unusable),
      );
      // It stopped, so it has no keys any more.
      expect(() => group.mediaKey(sender: _me), throwsA(CallKeyError.unusable));
      expect(() => group.shareKey(sender: _me), throwsA(CallKeyError.unusable));
      expect(
        () => create().setProposals(epoch: -1, proposals: []),
        throwsA(CallKeyError.unusable),
      );
      expect(
        () => CallDevice(identity: 'someone'),
        throwsA(CallKeyError.unusable),
      );
    });
  }, skip: Platform.isLinux ? false : 'Built for Linux tests only');
}
