import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';

const _me = 'me:1';
const _ben = 'ben:1';
const _cleo = 'cleo:1';
final _serverKey = Uint8List.fromList([9]);
final _bytes = base64Encode([1, 2, 3]);

/// The device key that a fake key package holds is its second half.
Uint8List _package(int id, int key) => Uint8List.fromList([id, key]);
String _key(int key) => base64Encode([key]);

class _Device extends Fake implements CallDevice {
  @override
  Uint8List keyPackage() => Uint8List(3);
  @override
  void dispose() {}
}

/// Stands in for the library, and does what the test says.
class _Speaker extends Fake implements SpeakerGroup {
  int now = 0;
  bool isStopped = false;
  bool removes = false;
  CallKeyError? refusesList;
  final offers = <String, Uint8List>{};
  final letInNow = <int>[];
  List<CallMember> others = [];

  /// Who is in the group after the next commit.
  List<CallMember>? next;

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List? takeGroupInfo() => Uint8List(4);
  @override
  Uint32List code() => Uint32List(6);
  @override
  Uint8List mediaKey() => Uint8List(32);
  @override
  List<CallMember> members() => [
    CallMember(identity: _me, deviceKey: Uint8List(1)),
    ...others,
  ];
  @override
  WhisperOffer offer({required String device, required List<int> keyPackage}) {
    offers[device] = Uint8List.fromList(keyPackage);
    return WhisperOffer(
      reference: Uint8List.fromList([keyPackage[0]]),
      deviceKey: Uint8List.fromList([keyPackage[1]]),
    );
  }

  @override
  void letIn({required List<int> reference}) => letInNow.add(reference.single);
  @override
  void withdraw({required String device}) => offers.remove(device);
  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) {
    if (refusesList case final error?) throw error;
  }

  @override
  bool isRemoving() => removes;
  @override
  NewCommit commit() => NewCommit(commit: Uint8List(5));
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    if (epoch != now) return CommitResult.outOfStep;
    now++;
    removes = false;
    others = next ?? others;
    return CommitResult.newEpoch;
  }

  @override
  void stop() => isStopped = true;
}

class _Listener extends Fake implements ListenerGroup {
  _Listener(this.speakerKey);

  int now = 4;
  int speakerKey;
  bool isStopped = false;
  CallKeyError? refusesCommit;
  CommitResult result = CommitResult.newEpoch;

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint32List code() => Uint32List(6);
  @override
  Uint8List mediaKey() => Uint8List(32);
  @override
  List<CallMember> members() => [
    CallMember(identity: _ben, deviceKey: Uint8List.fromList([speakerKey])),
    CallMember(identity: _me, deviceKey: Uint8List(1)),
    CallMember(identity: _cleo, deviceKey: Uint8List.fromList([3])),
  ];
  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) {}
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    if (refusesCommit case final error?) throw error;
    if (result == CommitResult.newEpoch) now++;
    return result;
  }

  @override
  void stop() => isStopped = true;
}

class _Call implements WhisperHost {
  final sent = <Map<String, Object?>>[];
  final inCall = <String, String>{};
  final trusted = <(String, String), DeviceTrust>{};
  final blocked = <String>{};
  @override
  String channelId = 'here';
  @override
  List<int>? serverKey = _serverKey;
  @override
  String? keyInCall(String identity) => inCall[identity];
  @override
  DeviceTrust trustOf(String userId, String deviceKey) =>
      trusted[(userId, deviceKey)] ?? DeviceTrust.notVerified;
  @override
  bool accepts(String userId) => !blocked.contains(userId);
  @override
  CallDevice newDevice() => _Device();
  @override
  void send(Map<String, Object?> message) => sent.add(message);

  Iterable<Object?> get types => sent.map((message) => message['type']);
}

void main() {
  late _Call call;
  late WhisperAgreement whispers;
  late List<_Speaker> groups;
  late _Listener listener;
  CallKeyError? refusesWelcome;

  /// Runs a test on a clock that only moves when told to.
  void testWhispers(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        call = _Call()
          ..inCall.addAll({_me: _key(0), _ben: _key(2), _cleo: _key(3)});
        groups = [];
        listener = _Listener(2);
        refusesWelcome = null;
        whispers = WhisperAgreement(
          me: _me,
          host: call,
          answers: WhisperAnswers(),
          onChanged: () {},
          create:
              ({
                required device,
                required groupId,
                required serverKey,
                required channelId,
              }) {
                groups.add(_Speaker());
                return groups.last;
              },
          join:
              ({
                required device,
                required groupId,
                required serverKey,
                required channelId,
                required speaker,
                required epoch,
                required confirmationTag,
                required welcome,
              }) {
                if (refusesWelcome case final error?) throw error;
                return listener;
              },
        );
        await body(tester);
        whispers.close();
        await tester.pump();
      });

  WhisperPlan plan() => whispers.plans.single;
  SentWhisper whisper() => plan().whisper!;
  bool mayWhisper() =>
      plan().whisper != null && whispers.mayWhisper(plan().whisper!);

  void receive(String type, [Map<String, Object?> more = const {}]) =>
      whispers.receive({'type': type, 'group_id': whisper().groupId, ...more});

  void offer(String device, int id, int key) => receive('whisper_offer', {
    'device': device,
    'key_package': base64Encode(_package(id, key)),
  });

  void list({bool commitNow = false}) => receive('whisper_proposals', {
    'epoch': groups.last.now,
    'proposals': <Object?>[],
    'commit_now': commitNow,
  });

  void commit(Map<String, int> listeners) {
    groups.last.next = [
      for (final MapEntry(key: identity, value: key) in listeners.entries)
        CallMember(identity: identity, deviceKey: Uint8List.fromList([key])),
    ];
    receive('whisper_commit', {'epoch': groups.last.now, 'commit': _bytes});
  }

  void start({Set<String>? people, String channel = 'here'}) {
    whispers.setTargets([
      WhisperTarget(keyId: 'k', channelId: channel, people: people),
    ]);
    receive('whisper_started');
    call.sent.clear();
  }

  /// Whispers to Ben, who is in our call.
  void startWithBen({Set<String>? people = const {'ben'}}) {
    start(people: people);
    offer(_ben, 1, 2);
    list(commitNow: true);
    commit({_ben: 2});
    call.sent.clear();
  }

  testWhispers('starts, lets someone from the call in, and may be heard', (
    _,
  ) async {
    whispers.setTargets([
      const WhisperTarget(keyId: 'k', channelId: 'here', people: {'ben'}),
    ]);
    expect(call.sent.single, {
      'type': 'whisper_start',
      'group_id': whisper().groupId,
      'channel_id': 'here',
      'to': {
        'people': ['ben'],
      },
      'group_info': base64Encode(Uint8List(4)),
    });
    receive('whisper_started');
    offer(_ben, 1, 2);
    expect(groups.single.letInNow, [1]);
    expect(call.sent.last['packages'], [
      base64Encode([1]),
    ]);
    expect(mayWhisper(), isFalse);
    list(commitNow: true);
    expect(call.sent.last['type'], 'whisper_commit');
    expect(mayWhisper(), isFalse);
    commit({_ben: 2});
    expect(mayWhisper(), isTrue);
    expect(whisper().listeners.single.isKnown, isTrue);
  });

  testWhispers('keeps out whoever was not chosen', (_) async {
    start(people: {'ben'});
    offer(_cleo, 1, 3);
    expect(groups.single.letInNow, isEmpty);
    expect(call.sent, isEmpty);
  });

  testWhispers('never lets in someone from the call with another key', (
    _,
  ) async {
    start(people: {'ben'});
    offer(_ben, 1, 7);
    expect(groups.single.letInNow, isEmpty);
    expect(plan().asking, isEmpty);
    expect(plan().impostors.single.identity, _ben);
    // Even if the person could say so somehow.
    whispers.answer(plan().impostors.single, mayListen: true);
    expect(groups.single.letInNow, isEmpty);
  });

  testWhispers('waits for a second device in our channel to join the call', (
    _,
  ) async {
    start(people: {'ben'});
    offer('ben:2', 1, 5);
    expect(groups.single.letInNow, isEmpty);
    expect(plan().asking, isEmpty);
    call.inCall['ben:2'] = _key(5);
    whispers.callChanged();
    expect(groups.single.letInNow, [1]);
  });

  testWhispers('asks once about a device elsewhere, by its key', (_) async {
    start(channel: 'there');
    offer('dan:1', 1, 4);
    expect(groups.single.letInNow, isEmpty);
    final asked = plan().asking.single;
    expect(asked.isKnown, isFalse);
    // The server puts another key in its place before the person answers.
    offer('dan:1', 2, 5);
    whispers.answer(asked, mayListen: true);
    expect(groups.single.letInNow, isEmpty);
    expect(plan().asking.single.deviceKey, _key(5));
    offer('dan:1', 3, 4);
    expect(groups.single.letInNow, [3]);
  });

  testWhispers('lets in a verified device, never one of someone else', (
    _,
  ) async {
    call.trusted[('dan', _key(4))] = DeviceTrust.verified;
    call.trusted[('eve', _key(4))] = DeviceTrust.wrongPerson;
    start(channel: 'there');
    offer('dan:1', 1, 4);
    expect(groups.single.letInNow, [1]);
    offer('eve:1', 2, 4);
    expect(groups.single.letInNow, [1]);
    expect(plan().impostors.single.userId, 'eve');
  });

  testWhispers('is silent while the server removes someone', (_) async {
    startWithBen();
    groups.last.removes = true;
    list();
    expect(mayWhisper(), isFalse);
    expect(whisper().isPaused, isTrue);
    list(commitNow: true);
    expect(mayWhisper(), isFalse);
    commit({_ben: 2});
    expect(mayWhisper(), isTrue);
  });

  testWhispers('is silent at once after choosing fewer people', (tester) async {
    start(people: {'ben', 'cleo'});
    offer(_ben, 1, 2);
    offer(_cleo, 2, 3);
    commit({_ben: 2, _cleo: 3});
    expect(mayWhisper(), isTrue);
    whispers.setTargets([
      const WhisperTarget(keyId: 'k', channelId: 'here', people: {'ben'}),
    ]);
    expect(mayWhisper(), isFalse);
    expect(call.sent.last['type'], 'whisper_choose');
    commit({_ben: 2});
    expect(mayWhisper(), isTrue);
    await tester.pump(const Duration(seconds: 20));
    expect(groups, hasLength(1));
  });

  testWhispers('starts anew if the server does not remove them', (
    tester,
  ) async {
    startWithBen(people: null);
    whispers.setTargets([
      const WhisperTarget(keyId: 'k', channelId: 'here', people: {'cleo'}),
    ]);
    await tester.pump(const Duration(seconds: 11));
    expect(groups.first.isStopped, isTrue);
    expect(groups, hasLength(2));
    expect(call.types, containsAllInOrder(['whisper_leave', 'whisper_start']));
    expect(mayWhisper(), isFalse);
  });

  testWhispers('ends when the server adds someone who was not let in', (
    tester,
  ) async {
    startWithBen();
    final id = whisper().groupId;
    groups.last.refusesList = CallKeyError.brokenRule;
    whispers.receive({
      'type': 'whisper_proposals',
      'group_id': id,
      'epoch': groups.last.now,
      'proposals': <Object?>[],
      'commit_now': true,
    });
    expect(plan().whisper, isNull);
    expect(plan().problem, WhisperProblem.notPrivate);
    expect(call.types, ['whisper_leave']);
    await tester.pump(const Duration(minutes: 2));
    whispers.callChanged();
    expect(groups, hasLength(1));
    whispers.pressed('k');
    expect(groups, hasLength(2));
  });

  testWhispers('ends when a listener is in the call with another key', (
    _,
  ) async {
    startWithBen();
    call.inCall[_ben] = _key(7);
    whispers.callChanged();
    expect(plan().problem, WhisperProblem.wrongDevice);
    expect(plan().whisper, isNull);
  });

  testWhispers('needs the server and the call', (_) async {
    startWithBen();
    call.serverKey = null;
    whispers.callChanged();
    expect(mayWhisper(), isFalse);
    call.serverKey = _serverKey;
    whispers.reconnected();
    expect(call.sent.single['type'], 'whisper_resume');
    // Someone may have been removed in the meantime.
    expect(mayWhisper(), isFalse);
    receive('whisper_resumed', {'epoch': groups.last.now});
    expect(mayWhisper(), isFalse);
    list();
    expect(mayWhisper(), isTrue);
  });

  testWhispers('starts again by itself once a minute', (tester) async {
    startWithBen();
    receive('whisper_ended', {'reason': 'over'});
    expect(groups, hasLength(2));
    expect(call.sent.single['again'], isTrue);
    receive('whisper_ended', {'reason': 'over'});
    expect(groups, hasLength(2));
    expect(plan().problem, WhisperProblem.keepsEnding);
    await tester.pump(const Duration(minutes: 1));
    whispers.pressed('k');
    receive('whisper_ended', {'reason': 'timed_out'});
    expect(groups, hasLength(4));
  });

  testWhispers('stays away after a refusal, until the key is pressed', (
    tester,
  ) async {
    whispers.setTargets([const WhisperTarget(keyId: 'k', channelId: 'there')]);
    receive('whisper_refused', {'about': 'whisper_start', 'code': 'forbidden'});
    expect(plan().problem, WhisperProblem.notAllowed);
    await tester.pump(const Duration(minutes: 2));
    expect(groups, hasLength(1));
    whispers.pressed('other');
    expect(groups, hasLength(1));
    whispers.pressed('k');
    expect(groups, hasLength(2));
  });

  testWhispers('names those who are not available after a while', (
    tester,
  ) async {
    start(people: {'ben', 'cleo'});
    offer(_ben, 1, 2);
    expect(plan().notAvailable, isEmpty);
    await tester.pump(const Duration(seconds: 3));
    expect(plan().notAvailable, {'cleo'});
  });

  testWhispers('leaves every group with its target', (_) async {
    startWithBen();
    whispers.setTargets([]);
    expect(groups.single.isStopped, isTrue);
    expect(call.types, ['whisper_leave']);
  });

  testWhispers('gives its keys only to the place of that whisper', (
    tester,
  ) async {
    startWithBen();
    final places = <String>{};
    final media = MediaKeys(
      me: whisper().keyName,
      write: (place, _, _) async => places.add(place),
      use: (_) async {},
      onFailed: () {},
    );
    whisper().giveKeysTo(media);
    await tester.pump();
    expect(media.slot, 1);
    expect(places, {'whisper:${whisper().groupId}'});
  });

  // Listening

  void heard(String type, [Map<String, Object?> more = const {}]) =>
      whispers.receive({'type': type, 'group_id': 'g', ...more});

  void invite({
    String speaker = _ben,
    String channel = 'here',
    List<int>? key,
  }) => heard('whisper_invite', {
    'channel_id': channel,
    'speaker': speaker,
    'server_key': base64Encode(key ?? _serverKey),
  });

  void welcome() => heard('whisper_welcome', {
    'epoch': 4,
    'confirmation_tag': _bytes,
    'welcome': _bytes,
  });

  testWhispers('listens to someone from the call', (_) async {
    invite();
    expect(call.sent.single['type'], 'whisper_accept');
    expect(whispers.heard, isEmpty);
    welcome();
    final one = whispers.heard.single;
    expect(one.speaker, _ben);
    expect(one.isSpeakerKnown, isTrue);
    expect(one.others.single.identity, _cleo);
    heard('whisper_commit', {
      'epoch': 4,
      'commit': _bytes,
      'proposals': <Object?>[],
    });
    expect(one.epoch, 5);
    heard('whisper_ended', {'reason': 'over'});
    expect(whispers.heard, isEmpty);
    expect(listener.isStopped, isTrue);
  });

  testWhispers('refuses invites that do not fit the call', (_) async {
    invite(channel: 'there');
    invite(key: [8]);
    invite(speaker: _me);
    call.blocked.add('ben');
    invite();
    expect(call.types, List.filled(4, 'whisper_leave'));
  });

  testWhispers('ignores an invite to a group that it is in', (_) async {
    invite();
    welcome();
    call.sent.clear();
    invite(speaker: _cleo);
    expect(call.sent, isEmpty);
    expect(whispers.heard.single.speaker, _ben);
    expect(whispers.isTaken('g'), isTrue);
  });

  testWhispers('refuses a speaker with another key than in the call', (
    _,
  ) async {
    listener.speakerKey = 7;
    invite();
    welcome();
    expect(whispers.heard, isEmpty);
    expect(call.types.last, 'whisper_leave');
  });

  testWhispers('marks a speaker who is not in the call', (_) async {
    call.inCall.remove(_ben);
    invite();
    welcome();
    expect(whispers.heard.single.isSpeakerKnown, isFalse);
    call.inCall[_ben] = _key(7);
    whispers.callChanged();
    expect(whispers.heard, isEmpty);
    expect(listener.isStopped, isTrue);
  });

  testWhispers('stops listening to someone who is blocked', (_) async {
    invite();
    welcome();
    call.blocked.add('ben');
    whispers.callChanged();
    expect(whispers.heard, isEmpty);
  });

  testWhispers('says what went wrong with a welcome or commit', (_) async {
    refusesWelcome = CallKeyError.unusable;
    invite();
    welcome();
    expect(call.sent.last, {
      'type': 'whisper_rejected',
      'group_id': 'g',
      'epoch': 4,
      'what': 'welcome',
    });
    refusesWelcome = CallKeyError.brokenRule;
    invite();
    welcome();
    expect(call.types.last, 'whisper_leave');
    refusesWelcome = null;
    for (final (error, answer) in [
      (CallKeyError.unusable, 'whisper_rejected'),
      (CallKeyError.missingProposal, 'whisper_out_of_step'),
      (CallKeyError.brokenRule, 'whisper_leave'),
    ]) {
      listener = _Listener(2)..refusesCommit = error;
      invite();
      welcome();
      heard('whisper_commit', {
        'epoch': 4,
        'commit': _bytes,
        'proposals': <Object?>[],
      });
      expect(call.types.last, answer);
      expect(whispers.heard, isEmpty);
    }
  });

  testWhispers('forgets a whisper if the server does not', (tester) async {
    invite();
    welcome();
    whispers.reconnected();
    expect(call.types.last, 'whisper_resume');
    await tester.pump(const Duration(seconds: 31));
    expect(whispers.heard, isEmpty);
  });
}
