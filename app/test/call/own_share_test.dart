import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/own_share.dart';
import 'package:null9/call/watch_agreement.dart';

import 'fake_key_holder.dart';
import 'fake_library.dart';

class _Device extends Fake implements CallDevice {
  @override
  void dispose() {}
}

class _Group extends Fake implements SpeakerGroup {
  int now = 0;
  List<String> viewers = [];

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List? takeGroupInfo() => Uint8List(4);
  @override
  Uint8List mediaKey() => Uint8List(32)..fillRange(0, 32, 100 + now);
  @override
  List<CallMember> members() => [
    for (final name in ['me:1', ...viewers])
      CallMember(identity: name, deviceKey: Uint8List(1)),
  ];
  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) {}
  @override
  NewCommit commit() => NewCommit(commit: Uint8List(5));
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    now++;
    return CommitResult.newEpoch;
  }

  @override
  void stop() {}
}

class _Host implements WatchHost {
  final sent = <Map<String, Object?>>[];
  @override
  List<int>? serverKey = [9];
  @override
  String? keyInCall(String identity) => null;
  @override
  WatchTrust trustOf(String userId, String deviceKey) => WatchTrust.known;
  @override
  List<String> sharesOf(String channelId, String userId) => const [];
  @override
  CallDevice newDevice() => _Device();
  @override
  void send(Map<String, Object?> message) => sent.add(message);
}

class _Picture implements SharePicture {
  final used = <SentKeys?>[];
  @override
  void use(SentKeys? keys) => used.add(keys);
}

void main() {
  late FakeLibrary library;
  late CallEncryption encryption;
  late _Host host;
  late List<_Group> groups;
  late WatchAgreement watching;
  late _Picture picture;
  late OwnShare own;
  late int changes;
  late int failures;

  void testShare(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        library = FakeLibrary(tester);
        encryption = await CallEncryption.withKeyForEach('me:1');
        host = _Host();
        groups = [];
        changes = failures = 0;
        OwnShare? made;
        watching = WatchAgreement(
          host: host,
          onChanged: () => made?.update(),
          create:
              ({
                required device,
                required groupId,
                required serverKey,
                required channelId,
              }) {
                groups.add(_Group());
                return groups.last;
              },
        );
        picture = _Picture();
        own = made = OwnShare(
          keys: watching.share('here')!,
          encryption: encryption,
          picture: picture,
          onChanged: () => changes++,
          onFailed: () => failures++,
        );
        await body(tester);
        watching.close();
        unawaited(encryption.dispose());
        await tester.pump(const Duration(seconds: 1));
      });

  void say(String type, [Map<String, Object?> more = const {}]) => watching
      .receive({'type': type, 'group_id': own.keys.group!.groupId, ...more});

  void change(List<String> viewers, {bool takenOut = false}) {
    say('watch_proposals', {
      'epoch': groups.last.now,
      'proposals': <Object?>[],
      'commit_now': true,
      'taken_out': takenOut,
    });
    groups.last.viewers = viewers;
    say('watch_commit', {
      'epoch': groups.last.now,
      'commit': base64Encode([1]),
      'proposals': <Object?>[],
    });
  }

  List<Object?> sending() => [
    for (final message in host.sent)
      if (message['type'] == 'watch_sending') message['epoch'],
  ];

  testShare('sends once the first viewer has a key of their own', (
    tester,
  ) async {
    say('watch_started');
    await tester.pump();
    expect(own.maySend, isFalse);
    final keys = picture.used.single!;
    expect(keys.name, own.keys.group!.keyName);
    expect(library.keys[(keys.name, 0)]!.first, 100);
    change(['ben:1']);
    await tester.pump();
    // They can't have the key from before, and still wait for this one.
    expect(own.maySend, isFalse);
    changes = 0;
    say('watch_everyone_ready', {'epoch': 1});
    await tester.pump();
    expect(own.maySend, isTrue);
    expect(changes, greaterThan(0));
    expect(sending(), [0, 1]);
  });

  testShare('goes on with the old key until everyone has the new one', (
    tester,
  ) async {
    say('watch_started');
    change(['ben:1']);
    await tester.pump(const Duration(seconds: 2));
    change(['ben:1', 'cleo:1']);
    await tester.pump();
    expect(own.maySend, isTrue);
    expect(sending(), isNot(contains(2)));
    await tester.pump(const Duration(seconds: 2));
    expect(sending().last, 2);
  });

  testShare('sends nothing from taking someone out to the next key', (
    tester,
  ) async {
    say('watch_started');
    change(['ben:1', 'cleo:1']);
    await tester.pump(const Duration(seconds: 2));
    final part = FakeKeyHolder();
    final keys = picture.used.single!.keys;
    await keys.lend(part, keys.me);
    expect(part.said.last, 'use 1');
    own.keys.takeOut('cleo');
    expect(own.maySend, isFalse);
    expect(part.said.last, 'use null');
    change(['ben:1'], takenOut: true);
    // The key that Cleo has is still in use for a moment.
    expect(own.maySend, isFalse);
    await tester.pump();
    expect(own.maySend, isTrue);
    expect(part.said.last, 'use 2');
  });

  testShare('goes on under another name in the next group', (tester) async {
    say('watch_started');
    change(['ben:1']);
    await tester.pump(const Duration(seconds: 2));
    final first = own.keys.group!;
    say('watch_ended', {'reason': 'gone'});
    expect(own.maySend, isFalse);
    expect(own.keys.group, isNot(first));
    expect(picture.used.last!.name, own.keys.group!.keyName);
    expect(picture.used.last!.name, isNot(first.keyName));
    say('watch_started');
    change(['ben:1']);
    await tester.pump(const Duration(seconds: 2));
    expect(own.maySend, isTrue);
  });

  testShare('sends nothing while we are out of the call', (tester) async {
    say('watch_started');
    change(['ben:1']);
    await tester.pump(const Duration(seconds: 2));
    encryption.hasKeys = false;
    expect(own.maySend, isFalse);
  });

  testShare('stops for good with the share', (tester) async {
    say('watch_started');
    change(['ben:1']);
    await tester.pump(const Duration(seconds: 2));
    own.keys.stop();
    expect(own.maySend, isFalse);
    expect(picture.used.last, isNull);
    expect(failures, 0);
  });
}
