// The library's own rules are tested in call-keys/. This tests that Dart can use it.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/frb_generated.dart';
import 'package:null9/call/keys/names.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/keys/whispers.dart';

import '../fake_secret_store.dart';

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

    List<int> keyOf(CallDevice device) => CallGroup.create(
      device: device,
      groupId: _groupId,
      serverKey: Uint8List(32),
    ).members().single.deviceKey;

    test('a device has the same key in its next call', () async {
      final devices = CallDevices();
      final first = await devices.forCall(_me);
      final key = keyOf(first);
      first.dispose();
      expect(keyOf(await devices.forCall(_me)), key);
      // Another server can give out the same name.
      expect(keyOf(await CallDevices().forCall(_me)), isNot(key));
      // Another account, or the same one after signing in again.
      final other = _me.replaceFirst(
        RegExp('.\$'),
        _me.endsWith('0') ? '1' : '0',
      );
      expect(keyOf(await devices.forCall(other)), isNot(key));

      final last = await devices.forCall(_me);
      devices.dispose();
      expect(keyOf(last), key);
      expect(keyOf(await devices.forCall(_me)), isNot(key));
    });

    group('a device key that is kept', () {
      late FakeSecretStore store;
      late List<DeviceKeyProblem> problems;
      setUp(() {
        store = FakeSecretStore();
        problems = [];
      });
      CallDevices open() => CallDevices(
        accountId: _me.split(':').first,
        store: store,
        onProblem: problems.add,
      );
      Future<List<int>> key([String identity = _me]) async =>
          keyOf(await open().forCall(identity));

      test('is the same after the app restarts', () async {
        final first = await key();
        expect(await key(), first);
        expect(problems, isEmpty);
      });

      test('is the same after signing in again', () async {
        final first = await key();
        final again = _me.replaceFirst(RegExp(':.{4}'), ':4e5f');
        expect(again, isNot(_me));
        expect(await key(again), first);
        expect(problems, isEmpty);
      });

      test('is made once when two calls ask for it together', () async {
        final devices = open();
        final both = await Future.wait([
          devices.forCall(_me),
          devices.forCall(_me),
        ]);
        expect(keyOf(both.first), keyOf(both.last));
        expect(store.log, ['load', 'save']);
      });

      test('is replaced when the store has lost it, and says so', () async {
        final first = await key();
        store.saved = null;
        final second = await key();
        expect(second, isNot(first));
        expect(problems, [DeviceKeyProblem.lost]);
        expect(await key(), second);
        expect(problems, hasLength(1));
      });

      test('is replaced when it is damaged, and says so', () async {
        await key();
        final good = store.saved!;
        for (final bad in ['', '[]', good.replaceFirst('I', 'J')]) {
          expect(bad, isNot(good));
          store.saved = bad;
          problems.clear();
          await key();
          expect(problems, [DeviceKeyProblem.lost], reason: bad);
        }
      });

      test('is never used under another name', () async {
        final first = await key();
        final other = _me.replaceFirst('2f1d', '3f1d');
        final devices = open();
        // The server can give us a false name at any time.
        expect(keyOf(await devices.forCall(other)), isNot(first));
        expect(keyOf(await devices.forCall(_me)), first);
        expect(store.log, ['load', 'save', 'load']);
        expect(await key(), first);
        expect(problems, isEmpty);
      });

      test('is left alone in a store that is locked', () async {
        final first = await key();
        store.isBroken = true;
        expect(await key(), isNot(first));
        expect(problems, [DeviceKeyProblem.notKept]);
        store.isBroken = false;
        expect(await key(), first);
      });

      test('is not saved after signing out in the meantime', () async {
        final devices = open();
        final asked = devices.forCall(_me);
        devices.dispose();
        await asked;
        await devices.forCall(_me);
        expect(store.log, ['load']);
      });
    });

    test('a saved device comes back with its key', () {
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

    test('finds names that look alike', () {
      final shapes = nameShapes(name: 'Ben');
      expect(nameShapes(name: '\u{412}\u{435}n '), anyElement(isIn(shapes)));
      expect(nameShapes(name: 'Tess'), isNot(anyElement(isIn(shapes))));
      expect(nameShapes(name: '\u{200b}'), isEmpty);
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
      final soundKey = group.soundKey(sender: _me);
      expect(soundKey, hasLength(32));
      expect([key, shareKey], isNot(contains(soundKey)));
      final cameraKey = group.cameraKey(sender: _me);
      expect(cameraKey, hasLength(32));
      expect([key, shareKey, soundKey], isNot(contains(cameraKey)));

      final sent = group.commit();
      expect(sent.welcome, isNull);
      expect(
        group.receiveCommit(epoch: 0, commit: sent.commit),
        CommitResult.newEpoch,
      );
      expect(group.epoch(), 1);
      expect(group.mediaKey(sender: _me), isNot(key));
      expect(group.shareKey(sender: _me), isNot(shareKey));
      expect(group.soundKey(sender: _me), isNot(soundKey));
      expect(group.cameraKey(sender: _me), isNot(cameraKey));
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

    test('starts a share, which has other keys than a whisper', () {
      SpeakerGroup group({required bool isShare}) =>
          (isShare ? SpeakerGroup.createForShare : SpeakerGroup.create)(
            device: CallDevice(identity: _me),
            groupId: _groupId,
            serverKey: Uint8List(32),
            channelId: _groupId,
          );
      final share = group(isShare: true);
      expect(share.takeGroupInfo(), isNotEmpty);
      expect(share.mediaKey(), hasLength(32));
      // Only whispers have a code for the whole group.
      expect(share.code, throwsA(CallKeyError.brokenRule));
      expect(group(isShare: false).code(), hasLength(6));
      // Nobody to compare with yet.
      final other = _me.replaceFirst('1:', '9:');
      expect(
        () => share.personCode(other: other),
        throwsA(isA<CallKeyError>()),
      );
    });

    test('starts a terminal, which has messages and no keys', () {
      final terminal = SpeakerGroup.createForTerminal(
        device: CallDevice(identity: _me),
        groupId: _groupId,
        serverKey: Uint8List(32),
        channelId: _groupId,
      );
      expect(terminal.takeGroupInfo(), isNotEmpty);
      for (final key in [
        terminal.mediaKey,
        terminal.soundKey,
        terminal.voiceKey,
      ]) {
        expect(key, throwsA(CallKeyError.brokenRule));
      }
      // Whole, 20 columns, 5 rows, and one of those has an "a".
      final picture = Uint8List.fromList([
        ...[1, 7, 0, 0, 0, 1, 0, 20, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 5],
        ...[0, 1, 0, 1, 1, 2, 0, 1, 0, 97],
        for (var row = 1; row < 5; row++) ...[row, 0, 0],
      ]);
      final read = readTerminalPicture(bytes: picture)!;
      expect((read.number, read.columns, read.height), (7, 20, 5));
      expect(read.rows, hasLength(5));
      final run = read.rows.first.runs.single;
      expect((run.text, run.color, run.bold), ('a', 0x0dbc79, true));
      expect(run.behind, terminalColors().$2);

      final sealed = terminal.sealPicture(picture: picture);
      expect(sealed.length, inInclusiveRange(1024, 2048));
      expect(terminal.sealPause().length, sealed.length);
      for (final wrong in [picture.sublist(1), picture.sublist(0, 30)]) {
        expect(readTerminalPicture(bytes: wrong), isNull);
        expect(
          () => terminal.sealPicture(picture: wrong),
          throwsA(CallKeyError.unusable),
        );
      }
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
      expect(() => group.soundKey(sender: _me), throwsA(CallKeyError.unusable));
      expect(
        () => group.cameraKey(sender: _me),
        throwsA(CallKeyError.unusable),
      );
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
