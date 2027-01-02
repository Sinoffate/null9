import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/frb_generated.dart';
import 'package:null9/call/media_keys.dart';

const _me =
    '2f1d3b5a-0000-4000-8000-000000000001:2f1d3b5a-0000-4000-8000-000000000002';
const _groupId = '2f1d3b5a-0000-4000-8000-000000000003';
final _bytes = base64Encode([1, 2, 3]);

class _Device extends Fake implements CallDevice {
  @override
  Uint8List keyPackage() => Uint8List(3);
}

/// Stands in for the library, and does what the test says.
class _Group extends Fake implements CallGroup {
  int now = 0;
  bool isStopped = false;
  List<Uint8List> listed = [];
  CallKeyError? refusesList;
  CallKeyError? refusesCommit;
  CommitResult result = CommitResult.newEpoch;

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List? takeGroupInfo() => Uint8List(4);
  @override
  List<CallMember> members() => [
    CallMember(identity: _me, deviceKey: Uint8List(32)),
  ];
  @override
  Uint32List callCode() => Uint32List(6);
  @override
  Uint32List personCode({required String other}) =>
      other == _me ? throw CallKeyError.unusable : Uint32List(12);
  @override
  Uint8List mediaKey({required String sender}) => Uint8List(32)..[0] = 1;
  @override
  Uint8List soundKey({required String sender}) => Uint8List(32)..[0] = 2;
  @override
  Uint8List cameraKey({required String sender}) => Uint8List(32)..[0] = 3;
  @override
  void stop() => isStopped = true;
  @override
  NewCommit commit() => NewCommit(commit: Uint8List(5));

  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) {
    if (refusesList case final error?) throw error;
    listed = proposals;
  }

  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    if (refusesCommit case final error?) throw error;
    if (epoch < now) return CommitResult.alreadyUsed;
    if (epoch > now) return CommitResult.outOfStep;
    if (result == CommitResult.newEpoch) now++;
    return result;
  }
}

void main() {
  late KeyAgreement keys;
  late _Group group;
  late List<Map<String, Object?>> sent;
  late List<String> events;
  late MediaKeys mediaKeys;

  /// The first byte of the last key in each place.
  late Map<String, int> placed;
  CallKeyError? refusesWelcome;

  /// What the library was told to use, one after the other.
  final slots = <int>[];

  /// Holds back the library until it completes.
  Completer<void>? mayUse;

  /// Runs a test on a clock that only moves when told to.
  void testKeys(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        sent = [];
        events = [];
        refusesWelcome = null;
        slots.clear();
        mayUse = null;
        group = _Group();
        placed = {};
        mediaKeys = MediaKeys(
          me: _me,
          sound: soundKeyOf(_me),
          write: (place, _, key) async => placed[place] = key.first,
          use: (slot) async {
            slots.add(slot);
            await mayUse?.future;
          },
          onFailed: () {},
        );
        keys = KeyAgreement(
          channelId: 'channel',
          device: _Device(),
          keys: mediaKeys,
          send: (message) {
            sent.add(message);
            events.add(message['type']! as String);
          },
          onChanged: () => events.add(keys.phase.name),
          create: ({required device, required groupId, required serverKey}) =>
              group = _Group(),
          join:
              ({
                required device,
                required groupId,
                required serverKey,
                required epoch,
                required confirmationTag,
                required welcome,
              }) {
                if (refusesWelcome case final error?) throw error;
                return group = _Group()..now = epoch;
              },
        );
        await body(tester);
        keys.leave();
        await tester.pump();
      });

  void receive(String type, [Map<String, Object?> more = const {}]) =>
      keys.receive({
        'type': type,
        'channel_id': 'channel',
        'group_id': _groupId,
        ...more,
      });

  void welcome() => receive('call_welcome', {
    'epoch': 4,
    'confirmation_tag': _bytes,
    'welcome': _bytes,
  });

  /// Joins a call that is in epoch 4.
  void enter() {
    keys.join();
    receive('call_wait', {'server_key': _bytes});
    welcome();
    expect(keys.phase, KeyPhase.ready);
    sent.clear();
    events.clear();
  }

  testKeys('gives a code for one person only while there are keys', (_) async {
    const other = 'someone else';
    expect(keys.personCode(other), isNull);
    enter();
    expect(keys.personCode(other), hasLength(12));
    expect(keys.personCode(_me), isNull);
    keys.leave();
    expect(keys.personCode(other), isNull);
  });

  void commit(int epoch, [Map<String, Object?> more = const {}]) =>
      receive('call_commit', {'epoch': epoch, 'commit': _bytes, ...more});

  void proposals(int epoch, {int? wait, List<String> list = const []}) =>
      receive('call_proposals', {
        'epoch': epoch,
        'proposals': list,
        'commit_after_ms': wait,
      });

  testKeys('the first person makes the group', (_) async {
    keys.join();
    expect(sent.single['type'], 'call_join');
    receive('call_create_group', {'server_key': _bytes});
    expect(sent.last['type'], 'call_group_created');
    expect(sent.last['group_id'], _groupId);
    expect(sent.last['group_info'], base64Encode(Uint8List(4)));
    expect(keys.phase, KeyPhase.ready);
  });

  testKeys('others wait for a welcome', (_) async {
    keys.join();
    welcome(); // Not told to wait yet.
    expect(keys.phase, KeyPhase.joining);
    receive('call_wait', {'server_key': _bytes});
    expect(keys.phase, KeyPhase.joining);
    welcome();
    expect(keys.phase, KeyPhase.ready);
    expect(keys.members.single.identity, _me);
    expect(sent.last, {
      'type': 'call_ready',
      'channel_id': 'channel',
      'group_id': _groupId,
      'epoch': 4,
    });
  });

  testKeys('commits only when it is its turn', (tester) async {
    enter();
    proposals(4, list: [_bytes]);
    await tester.pump(const Duration(minutes: 1));
    expect(sent, isEmpty);
    proposals(4, wait: 500, list: [_bytes, _bytes]);
    await tester.pump(const Duration(milliseconds: 499));
    expect(sent, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(group.listed, hasLength(2));
    expect(sent.single['type'], 'call_commit');
    expect(sent.single['epoch'], 4);
    expect(sent.single.containsKey('welcome'), isFalse);
  });

  testKeys('makes the hourly change of keys without proposals', (tester) async {
    enter();
    proposals(4, wait: 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent.single['type'], 'call_commit');
  });

  testKeys('does not commit after someone else did, or for another epoch', (
    tester,
  ) async {
    enter();
    proposals(4, wait: 500);
    commit(4);
    proposals(4, wait: 500);
    proposals(6, wait: 500);
    await tester.pump(const Duration(seconds: 1));
    expect(sent.map((message) => message['type']), ['call_ready']);
    expect(sent.single['epoch'], 5);
  });

  testKeys('does not commit a list that it refuses', (tester) async {
    enter();
    group.refusesList = CallKeyError.brokenRule;
    proposals(4, wait: 0, list: [_bytes]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, isEmpty);
    expect(keys.phase, KeyPhase.ready);
  });

  testKeys('takes the proposals of a repeated commit first', (_) async {
    enter();
    commit(4, {
      'proposals': [_bytes],
    });
    expect(group.listed, hasLength(1));
    expect(sent.single['type'], 'call_ready');
  });

  testKeys('ignores an old commit', (_) async {
    enter();
    commit(3);
    expect(events, isEmpty);
  });

  // Someone who was just removed may know the old keys, so stopping comes first.
  for (final (what, error, epoch, phase, answer) in [
    ('it missed one', null, 6, KeyPhase.joining, 'call_out_of_step'),
    (
      'it never got a proposal',
      CallKeyError.missingProposal,
      4,
      KeyPhase.joining,
      'call_out_of_step',
    ),
    (
      'the commit is damaged',
      CallKeyError.unusable,
      4,
      KeyPhase.joining,
      'call_rejected',
    ),
    (
      'the commit breaks a rule',
      CallKeyError.brokenRule,
      4,
      KeyPhase.notPrivate,
      'call_leave',
    ),
  ]) {
    testKeys('stops, then says so, when $what', (_) async {
      enter();
      final old = group..refusesCommit = error;
      commit(epoch);
      expect(events, [phase.name, answer]);
      expect(old.isStopped, isTrue);
      expect(keys.members, isEmpty);
      // It has nothing more to do with that group.
      events.clear();
      commit(4);
      welcome();
      expect(events, isEmpty);
    });
  }

  testKeys('only the person can come back after a broken rule', (_) async {
    enter();
    group.refusesCommit = CallKeyError.brokenRule;
    commit(4);
    sent.clear();
    receive('call_rejoin', {'reason': 'rejected'});
    receive('call_create_group', {'server_key': _bytes});
    keys.reconnected();
    expect(sent, isEmpty);
    expect(keys.phase, KeyPhase.notPrivate);
    keys.join();
    expect(sent.single['type'], 'call_join');
  });

  testKeys('rejects a welcome that it cannot use', (_) async {
    refusesWelcome = CallKeyError.unusable;
    keys.join();
    receive('call_wait', {'server_key': _bytes});
    welcome();
    expect(sent.last['type'], 'call_rejected');
    expect(sent.last['what'], 'welcome');
    expect(sent.last['group_id'], _groupId);
    expect(keys.phase, KeyPhase.joining);
  });

  testKeys('joins again when told to', (_) async {
    enter();
    receive('call_rejoin', {'group_id': null, 'reason': 'new_group'});
    expect(events, ['joining', 'call_join']);
    expect(keys.reason, 'new_group');
  });

  testKeys('stops when the call ends or it is removed', (_) async {
    enter();
    receive('call_ended', {'group_id': null, 'reason': 'removed'});
    expect(keys.phase, KeyPhase.ended);
    expect(keys.reason, 'removed');
    expect(sent, isEmpty);

    enter();
    group.result = CommitResult.removed;
    commit(4);
    expect(events, ['ended']);
  });

  testKeys('ignores other channels, other groups and nonsense', (_) async {
    enter();
    keys.receive({'type': 'call_ended', 'channel_id': 'other'});
    receive('call_commit', {'group_id': 'x', 'epoch': 4, 'commit': _bytes});
    receive('call_commit', {'epoch': '4', 'commit': _bytes});
    receive('call_commit', {'epoch': 4, 'commit': '%'});
    receive('call_proposals', {
      'epoch': 4,
      'proposals': [1],
    });
    receive('call_something_new');
    expect(events, isEmpty);
  });

  testKeys('carries on after a lost connection', (_) async {
    enter();
    keys.reconnected();
    expect(sent.single['type'], 'call_resume');
    expect(sent.single['epoch'], 4);
    expect(sent.single['confirmation_tag'], base64Encode(Uint8List(2)));
    expect(keys.phase, KeyPhase.ready);
    // The server no longer knows it.
    receive('call_refused', {'about': 'call_resume', 'code': 'not_in_call'});
    expect(sent.last['type'], 'call_join');
  });

  /// This device goes to another network.
  Future<void> move(WidgetTester tester) async {
    await tester.pump();
    slots.clear();
    keys.networkChanged();
    expect(keys.isHeld, isTrue);
    expect(keys.phase, KeyPhase.ready);
    keys.reconnected();
  }

  testKeys('after a move, sends again once the server names the same keys', (
    tester,
  ) async {
    enter();
    await move(tester);
    await tester.pump(const Duration(seconds: 20));
    expect(keys.isHeld, isTrue);
    receive('call_resumed', {'epoch': 4});
    await tester.pump();
    expect(keys.isHeld, isFalse);
    expect(slots, isEmpty);
  });

  testKeys('after a move, sends nothing until it uses the newest keys', (
    tester,
  ) async {
    enter();
    await move(tester);
    receive('call_resumed', {'epoch': 6});
    await tester.pump();
    expect(keys.isHeld, isTrue);
    commit(4);
    await tester.pump();
    expect(keys.isHeld, isTrue);
    expect(slots, isEmpty);
    final isSet = mayUse = Completer<void>();
    commit(5);
    await tester.pump();
    // At once, and not after the usual 2 seconds. But not before the library does.
    expect(slots, [6]);
    expect(keys.isHeld, isTrue);
    isSet.complete();
    await tester.pump();
    expect(keys.isHeld, isFalse);
  });

  testKeys('waits anew when it moves again', (tester) async {
    enter();
    await move(tester);
    receive('call_resumed', {'epoch': 5});
    keys
      ..networkChanged()
      ..reconnected();
    commit(4);
    await tester.pump();
    expect(keys.isHeld, isTrue);
    receive('call_resumed', {'epoch': 5});
    await tester.pump();
    expect(keys.isHeld, isFalse);
  });

  testKeys('after a move, joins again when the server says nothing', (
    tester,
  ) async {
    enter();
    await move(tester);
    receive('call_resumed');
    await tester.pump(const Duration(seconds: 30));
    expect(keys.phase, KeyPhase.joining);
    expect(keys.isHeld, isFalse);
  });

  testKeys('a move holds nothing back without keys', (tester) async {
    keys.join();
    keys.networkChanged();
    expect(keys.isHeld, isFalse);
  });

  void refuse(String about, String code) =>
      receive('call_refused', {'about': about, 'code': code});

  List<Object?> types() => [for (final message in sent) message['type']];

  for (final code in ['slow_down', 'unavailable']) {
    testKeys('resumes again after 5 seconds when told $code', (tester) async {
      enter();
      keys.reconnected();
      refuse('call_resume', code);
      await tester.pump(const Duration(milliseconds: 4999));
      expect(types(), ['call_resume']);
      await tester.pump(const Duration(milliseconds: 1));
      expect(types(), ['call_resume', 'call_resume']);
      receive('call_resumed', {'epoch': 4});
      await tester.pump(const Duration(minutes: 1));
      expect(events, ['call_resume', 'call_resume']);
    });
  }

  testKeys('stops and joins again when it was not resumed for 30 seconds', (
    tester,
  ) async {
    enter();
    keys.reconnected();
    // Trying again does not make the wait longer.
    for (var i = 0; i < 5; i++) {
      refuse('call_resume', 'unavailable');
      await tester.pump(const Duration(seconds: 5));
    }
    await tester.pump(const Duration(milliseconds: 4999));
    expect(keys.phase, KeyPhase.ready);
    events.clear();
    await tester.pump(const Duration(milliseconds: 1));
    expect(events, ['joining', 'call_join']);
    await tester.pump(const Duration(minutes: 1));
    expect(events, hasLength(2));
  });

  testKeys('leaves when it may not resume', (tester) async {
    enter();
    keys.reconnected();
    refuse('call_resume', 'forbidden');
    expect(keys.phase, KeyPhase.ended);
    expect(keys.reason, 'forbidden');
    await tester.pump(const Duration(minutes: 1));
    expect(types(), ['call_resume']);
  });

  testKeys('joins again when resuming is refused for another reason', (
    _,
  ) async {
    enter();
    keys.reconnected();
    refuse('call_resume', 'invalid');
    expect(events, ['call_resume', 'joining', 'call_join']);
  });

  for (final (error, about) in [
    (CallKeyError.unusable, 'call_rejected'),
    (CallKeyError.missingProposal, 'call_out_of_step'),
  ]) {
    testKeys('joins again 5 seconds after its $about was refused', (
      tester,
    ) async {
      enter();
      group.refusesCommit = error;
      commit(4);
      refuse(about, 'slow_down');
      await tester.pump(const Duration(milliseconds: 4999));
      expect(types(), [about]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(types(), [about, 'call_join']);
    });

    testKeys('does not join again if it got a place after $about', (
      tester,
    ) async {
      enter();
      group.refusesCommit = error;
      commit(4);
      receive('call_wait', {'server_key': _bytes});
      refuse(about, 'slow_down');
      await tester.pump(const Duration(minutes: 1));
      expect(types(), [about]);
    });
  }

  testKeys('joins again after losing the connection while joining', (_) async {
    keys.join();
    keys.reconnected();
    expect(sent.map((message) => message['type']), ['call_join', 'call_join']);
  });

  testKeys('says why it may not join, and slows down when asked', (
    tester,
  ) async {
    keys.join();
    receive('call_refused', {'about': 'call_join', 'code': 'slow_down'});
    await tester.pump(const Duration(milliseconds: 4999));
    expect(sent, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, hasLength(2));
    receive('call_refused', {'about': 'call_join', 'code': 'full'});
    expect(keys.phase, KeyPhase.ended);
    expect(keys.reason, 'full');
  });

  testKeys('knows the key of the server only while it has keys', (_) async {
    keys.join();
    receive('call_wait', {'server_key': _bytes});
    expect(keys.serverKey, isNull);
    welcome();
    expect(keys.serverKey, base64Decode(_bytes));
    keys.join();
    expect(keys.serverKey, isNull);
    receive('call_create_group', {'server_key': _bytes});
    expect(keys.serverKey, base64Decode(_bytes));
  });

  test('works with the real library', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(
        'build/native_assets/linux/libnull9_call_keys_bridge.so',
      ),
    );

    /// What the library was told to use, one after the other.
    final slots = <int>[];
    final sent = <Map<String, Object?>>[];
    final keys = KeyAgreement(
      channelId: 'channel',
      device: CallDevice(identity: _me),
      keys: MediaKeys(
        me: _me,
        write: (_, _, _) async {},
        use: (slot) async => slots.add(slot),
        onFailed: () => fail('The library refused a key'),
      ),
      send: sent.add,
      onChanged: () {},
    );
    Map<String, Object?> from(String type, Map<String, Object?> more) => {
      'type': type,
      'channel_id': 'channel',
      'group_id': _groupId,
      ...more,
    };
    keys.join();
    keys.receive(
      from('call_create_group', {'server_key': base64Encode(Uint8List(32))}),
    );
    final code = keys.code;
    keys.receive(
      from('call_proposals', {
        'epoch': 0,
        'proposals': <Object?>[],
        'commit_after_ms': 0,
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    keys
      ..receive(
        from('call_commit', {'epoch': 0, 'commit': sent.last['commit']}),
      )
      ..receive(from('call_everyone_ready', {'epoch': 1}));
    await Future<void>.delayed(Duration.zero);
    expect(sent.last['type'], 'call_ready');
    expect(slots, [0, 1]);
    expect(keys.code, isNot(code));
    keys.leave();
  }, skip: Platform.isLinux ? false : 'Built for Linux tests only');
}
