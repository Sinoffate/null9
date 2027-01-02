import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/pointing.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_agreement.dart';

import 'fake_key_holder.dart';

const _me = 'me:1';
const _ben = 'ben:1';
const _cleo = 'cleo:1';
final _serverKey = Uint8List.fromList([9]);
final _bytes = base64Encode([1, 2, 3]);

String _key(int key) => base64Encode([key]);

class _Device extends Fake implements CallDevice {
  @override
  bool isDisposed = false;
  @override
  Uint8List keyPackage() => Uint8List(3);
  @override
  void dispose() => isDisposed = true;
}

/// Stands in for the library, and does what the test says.
class _Sharer extends Fake implements SpeakerGroup {
  int now = 0;
  bool isStopped = false;
  CallKeyError? refusesList;
  final letInNow = <int>[];
  final withdrawn = <String>[];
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
  Uint8List mediaKey() => Uint8List(32)..[0] = 100 + now;
  @override
  Uint8List soundKey() => Uint8List(32)..[0] = 200 + now;
  @override
  Uint8List voiceKey() => Uint8List(32)..[0] = 150 + now;
  @override
  List<CallMember> members() => [
    CallMember(identity: _me, deviceKey: Uint8List(1)),
    ...others,
  ];

  /// The device key that a fake key package holds is its second half.
  @override
  WhisperOffer offer({required String device, required List<int> keyPackage}) =>
      WhisperOffer(
        reference: Uint8List.fromList([keyPackage[0]]),
        deviceKey: Uint8List.fromList([keyPackage[1]]),
      );
  @override
  void letIn({required List<int> reference}) => letInNow.add(reference.single);
  @override
  void withdraw({required String device}) => withdrawn.add(device);
  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) {
    if (refusesList case final error?) throw error;
  }

  @override
  NewCommit commit() => NewCommit(commit: Uint8List(5));
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    if (epoch != now) return CommitResult.outOfStep;
    now++;
    others = next ?? others;
    return CommitResult.newEpoch;
  }

  /// Who was let point, and whether it rests.
  final said = <(String?, bool)>[];
  bool isChanging = false;
  HeardPointing? hears;
  @override
  Uint8List letPoint({String? who, required bool rests}) {
    if (isChanging) throw CallKeyError.unusable;
    said.add((who, rests));
    return Uint8List(6);
  }

  @override
  HeardPointing hear({required List<int> message}) =>
      hears ?? (throw CallKeyError.brokenRule);

  @override
  void stop() => isStopped = true;

  bool refusesToSeal = false;
  @override
  Uint8List sealPicture({required List<int> picture}) =>
      refusesToSeal ? throw CallKeyError.brokenRule : Uint8List.fromList([1]);
  @override
  Uint8List sealPause() => Uint8List.fromList([2]);
}

class _Viewer extends Fake implements ListenerGroup {
  int now = 4;
  int sharerKey = 2;
  bool isStopped = false;
  CallKeyError? refusesCommit;
  CommitResult result = CommitResult.newEpoch;

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List mediaKey() => Uint8List(32)..[0] = 100 + now;
  @override
  Uint8List soundKey() => Uint8List(32)..[0] = 200 + now;
  @override
  Uint8List voiceKey() => Uint8List(32)..[0] = 150 + now;
  @override
  List<CallMember> members() => [
    CallMember(identity: _ben, deviceKey: Uint8List.fromList([sharerKey])),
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

  final pointed = <PointerSpot?>[];
  bool mayPoint = true;
  HeardPointing? hears;
  @override
  Uint8List point({PointerSpot? spot}) {
    if (!mayPoint) throw CallKeyError.brokenRule;
    pointed.add(spot);
    return Uint8List(7);
  }

  @override
  HeardPointing hear({required List<int> message}) =>
      hears ?? (throw CallKeyError.brokenRule);

  @override
  void stop() => isStopped = true;
  @override
  TerminalNews open({required List<int> message}) =>
      const TerminalNews(kind: TerminalNewsKind.paused);
}

class _Host implements WatchHost {
  @override
  String? identity = 'me:1';
  final sent = <Map<String, Object?>>[];
  final inCall = <String, String>{};
  final trusted = <(String, String), WatchTrust>{};
  final groups = <String, List<String>>{};
  final devices = <_Device>[];
  @override
  List<int>? serverKey = _serverKey;
  @override
  String? keyInCall(String identity) => inCall[identity];
  @override
  WatchTrust trustOf(String userId, String deviceKey) =>
      trusted[(userId, deviceKey)] ?? WatchTrust.notCompared;
  @override
  List<String> sharesOf(String channelId, String userId) =>
      groups[userId] ?? const [];
  @override
  CallDevice newDevice() {
    devices.add(_Device());
    return devices.last;
  }

  @override
  Set<ShareFormat> playableFormats = const {};
  @override
  void cannotPlay(ShareFormat format) {
    failed.add(format);
    playableFormats = playableFormats.difference({format});
  }

  final failed = <ShareFormat>[];

  @override
  void send(Map<String, Object?> message) => sent.add(message);

  List<Object?> get types => [for (final message in sent) message['type']];
}

void main() {
  late _Host host;
  late WatchAgreement watching;
  late List<_Sharer> groups;
  late List<_Viewer> joined;
  late int changes;
  CallKeyError? refusesWelcome;

  /// Runs a test on a clock that only moves when told to.
  void testWatching(
    String name,
    Future<void> Function(WidgetTester) body, {
    bool isForTerminals = false,
  }) => testWidgets(name, (tester) async {
    host = _Host()
      ..inCall.addAll({_me: _key(0), _ben: _key(2)})
      ..groups['ben'] = ['g'];
    groups = [];
    joined = [];
    changes = 0;
    refusesWelcome = null;
    watching =
        (isForTerminals ? WatchAgreement.forTerminals : WatchAgreement.new)(
          host: host,
          onChanged: () => changes++,
          create:
              ({
                required device,
                required groupId,
                required serverKey,
                required channelId,
              }) {
                groups.add(_Sharer());
                return groups.last;
              },
          join:
              ({
                required device,
                required groupId,
                required serverKey,
                required channelId,
                required sharer,
                required epoch,
                required confirmationTag,
                required welcome,
              }) {
                if (refusesWelcome case final error?) throw error;
                joined.add(_Viewer());
                return joined.last;
              },
        );
    await body(tester);
    watching.close();
    // Nothing may be left to run.
    await tester.pump();
  });

  void receive(
    String group,
    String type, [
    Map<String, Object?> more = const {},
  ]) => watching.receive({'type': type, 'group_id': group, ...more});

  group('someone who shares', () {
    late SharedWatch share;
    String id() => share.group!.groupId;

    void offer(String device, int package, int key, [Object? formats]) =>
        receive(id(), 'watch_offer', {
          'device': device,
          'key_package': base64Encode([package, key]),
          'formats': ?formats,
        });

    void list({bool commitNow = true, bool takenOut = false}) =>
        receive(id(), 'watch_proposals', {
          'epoch': groups.last.now,
          'proposals': <Object?>[],
          'commit_now': commitNow,
          'taken_out': takenOut,
        });

    void commit(Map<String, int> viewers) {
      groups.last.next = [
        for (final MapEntry(key: identity, value: key) in viewers.entries)
          CallMember(identity: identity, deviceKey: Uint8List.fromList([key])),
      ];
      receive(id(), 'watch_commit', {
        'epoch': groups.last.now,
        'commit': _bytes,
        'proposals': <Object?>[],
      });
    }

    void start() {
      share = watching.share('here')!;
      receive(id(), 'watch_started');
      host.sent.clear();
    }

    void startWithBen() {
      start();
      offer(_ben, 1, 2);
      list();
      commit({_ben: 2});
      host.sent.clear();
    }

    testWatching('sends nothing until someone from the call is let in', (
      _,
    ) async {
      share = watching.share('here')!;
      expect(host.sent.single, {
        'type': 'watch_start',
        'group_id': id(),
        'channel_id': 'here',
        'group_info': base64Encode(Uint8List(4)),
      });
      expect(host.devices.single.isDisposed, isTrue);
      expect(share.group!.nameOf(WatchTrack.picture), 'watch:${id()}');
      expect(share.group!.nameOf(WatchTrack.voice), 'watch-voice:${id()}');
      receive(id(), 'watch_started');
      offer(_ben, 1, 2);
      expect(groups.single.letInNow, [1]);
      expect(host.sent.last['packages'], [_key(1)]);
      list(commitNow: false);
      expect(host.types.last, 'watch_let_in');
      list();
      expect(host.sent.last['type'], 'watch_commit');
      expect(share.maySend, isFalse);
      commit({_ben: 2});
      expect(share.maySend, isTrue);
      expect(share.viewers.single.trust, WatchTrust.known);
      commit({});
      expect(share.maySend, isFalse);
    });

    testWatching('knows the formats that everyone who watches can play', (
      _,
    ) async {
      const h265 = ShareFormat.h265;
      const av1 = ShareFormat.av1;
      start();
      expect(share.formats, {h265, av1});
      // Also before they are in the group, so that the first picture is right.
      offer(_ben, 1, 2, ['h265', 'av1', 'h266', 7]);
      expect(share.formats, {h265, av1});
      host.trusted[('cleo', _key(3))] = WatchTrust.warned;
      offer(_cleo, 2, 3, ['av1']);
      // Not while they wait for the person's answer.
      expect(share.formats, {h265, av1});
      share.answer(share.questions.single, mayWatch: true);
      expect(share.formats, {av1});
      list();
      commit({_ben: 2, _cleo: 3});
      expect(share.formats, {av1});
      // Ben asks again from an app that says nothing, or through an older server.
      offer(_ben, 3, 2);
      expect(share.formats, isEmpty);
      list();
      commit({_cleo: 3});
      expect(share.formats, isEmpty);
      receive(id(), 'watch_offer_ended', {'device': _ben});
      expect(share.formats, {av1});
      commit({});
      expect(share.formats, {h265, av1});
    });

    testWatching('shares a stream without a call, under its own server key', (
      _,
    ) async {
      host
        ..serverKey = null
        ..inCall.clear();
      share = watching.share('here', stream: (id: 'hills', serverKey: [9]))!;
      expect(host.sent.single, {
        'type': 'watch_start',
        'group_id': id(),
        'channel_id': 'here',
        'group_info': base64Encode(Uint8List(4)),
        'stream_id': 'hills',
        'outside': true,
      });
      receive(id(), 'watch_started');
      offer(_ben, 1, 2);
      list();
      commit({_ben: 2});
      expect(share.maySend, isTrue);
      // Nothing here can tell who of them is in the call, so nobody passes for known.
      expect(share.viewers.single.trust, WatchTrust.notCompared);
      receive(id(), 'watch_ended', {'reason': 'over'});
      expect(share.end, OwnShareEnd.over);
      expect(share.maySend, isFalse);
    });

    testWatching('a share in the call can be a stream, and ends with it', (
      tester,
    ) async {
      share = watching.share('here', streamId: 'hills')!;
      expect(host.sent.single['stream_id'], 'hills');
      expect(host.sent.single, isNot(contains('outside')));
      receive(id(), 'watch_started');
      var isOver = false;
      unawaited(share.ended.then((_) => isOver = true));
      await tester.pump();
      expect(isOver, isFalse);
      receive(id(), 'watch_ended', {'reason': 'not_in_call'});
      await tester.pump();
      expect(share.end, OwnShareEnd.notInCall);
      expect(isOver, isTrue);
    });

    testWatching('a share in the call goes on without a stream that is over', (
      _,
    ) async {
      share = watching.share('here', streamId: 'hills')!;
      final refused = {'about': 'watch_start', 'code': 'forbidden'};
      receive(id(), 'watch_refused', refused);
      expect(share.end, isNull);
      expect(host.sent.last['type'], 'watch_start');
      expect(host.sent.last, isNot(contains('stream_id')));
      expect(share.streamId, isNull);
      // Without one, the refusal is about the share.
      receive(id(), 'watch_refused', refused);
      expect(share.end, OwnShareEnd.removed);
    });

    testWatching('a stream refuses a key other than that in our call', (
      _,
    ) async {
      share = watching.share('here', stream: (id: 'hills', serverKey: [9]))!;
      receive(id(), 'watch_started');
      offer(_ben, 1, 7);
      expect(groups.single.letInNow, isEmpty);
    });

    testWatching('refuses someone from the call with another key', (_) async {
      start();
      offer(_ben, 1, 7);
      expect(groups.single.letInNow, isEmpty);
      expect(share.questions, isEmpty);
    });

    testWatching('lets in a stranger, and says that nobody compared', (
      _,
    ) async {
      start();
      offer(_cleo, 1, 3);
      expect(groups.single.letInNow, [1]);
      list();
      commit({_cleo: 3});
      expect(share.viewers.single.trust, WatchTrust.notCompared);
    });

    testWatching('asks once about a device with a warning, by its key', (
      _,
    ) async {
      host.trusted[('cleo', _key(3))] = WatchTrust.warned;
      host.trusted[('cleo', _key(4))] = WatchTrust.warned;
      start();
      offer(_cleo, 1, 3);
      expect(groups.single.letInNow, isEmpty);
      final asked = share.questions.single;
      // The server puts another key in its place before the person answers.
      offer(_cleo, 2, 4);
      share.answer(asked, mayWatch: true);
      expect(groups.single.letInNow, isEmpty);
      expect(share.questions.single.deviceKey, _key(4));
      share.answer(share.questions.single, mayWatch: false);
      expect(share.questions, isEmpty);
      offer(_cleo, 3, 4);
      expect(share.questions, isEmpty);
      expect(groups.single.letInNow, isEmpty);
      offer(_cleo, 4, 3);
      expect(groups.single.letInNow, [4]);
    });

    testWatching('the question goes away when they stop asking', (_) async {
      host.trusted[('cleo', _key(3))] = WatchTrust.warned;
      start();
      offer(_cleo, 1, 3);
      receive(id(), 'watch_offer_ended', {'device': _cleo});
      expect(share.questions, isEmpty);
      expect(groups.single.withdrawn, [_cleo]);
    });

    testWatching('waits with everyone while it does not know the call', (
      _,
    ) async {
      start();
      host.serverKey = null;
      host.inCall.clear();
      offer(_ben, 1, 7);
      expect(groups.single.letInNow, isEmpty);
      host.serverKey = _serverKey;
      host.inCall[_ben] = _key(2);
      watching.callChanged();
      expect(groups.single.letInNow, isEmpty);
      offer(_ben, 2, 2);
      expect(groups.single.letInNow, [2]);
    });

    testWatching('sends nothing until someone taken out is gone', (_) async {
      startWithBen();
      offer(_cleo, 2, 3);
      list();
      commit({_ben: 2, _cleo: 3});
      host.sent.clear();
      share.takeOut('cleo');
      expect(share.maySend, isFalse);
      expect(share.isTakingOut('cleo'), isTrue);
      expect(host.sent.single['type'], 'watch_take_out');
      expect(host.sent.single['user_id'], 'cleo');
      // The server offers them again.
      offer('cleo:2', 3, 5);
      expect(groups.single.letInNow, [1, 2]);
      list(takenOut: true);
      expect(share.maySend, isFalse);
      commit({_ben: 2});
      expect(share.maySend, isTrue);
      expect(groups, hasLength(1));
    });

    testWatching('starts without them if the server keeps them in', (
      tester,
    ) async {
      startWithBen();
      share.takeOut('ben');
      await tester.pump(const Duration(seconds: 9));
      expect(groups, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
      expect(groups, hasLength(2));
      expect(groups.first.isStopped, isTrue);
      expect(host.sent.last['type'], 'watch_start');
      expect(host.sent.last['without'], ['ben']);
      offer(_ben, 1, 2);
      expect(groups.last.letInNow, isEmpty);
    });

    testWatching('a dishonest server that adds someone ends the share', (
      _,
    ) async {
      startWithBen();
      groups.single.refusesList = CallKeyError.brokenRule;
      list();
      expect(share.end, OwnShareEnd.notPrivate);
      expect(share.maySend, isFalse);
      expect(groups.single.isStopped, isTrue);
      expect(host.types, ['watch_leave']);
    });

    testWatching('makes no commit from a list that it can not use', (_) async {
      startWithBen();
      groups.single.refusesList = CallKeyError.unusable;
      list();
      expect(host.sent, isEmpty);
      expect(share.end, isNull);
    });

    testWatching('starts again when the group is gone, 3 times a minute', (
      tester,
    ) async {
      start();
      for (var i = 0; i < 3; i++) {
        receive(id(), 'watch_ended', {'reason': 'gone'});
        expect(groups, hasLength(i + 2));
      }
      receive(id(), 'watch_ended', {'reason': 'gone'});
      expect(groups, hasLength(4));
      expect(share.maySend, isFalse);
      expect(share.end, isNull);
      await tester.pump(const Duration(minutes: 1));
      expect(groups, hasLength(5));
    });

    testWatching('ends when it may not share any more', (_) async {
      start();
      receive(id(), 'watch_ended', {'reason': 'something new'});
      expect(share.end, OwnShareEnd.removed);
      expect(groups.single.isStopped, isTrue);
    });

    testWatching('ends when we are not in the call any more', (_) async {
      start();
      receive(id(), 'watch_ended', {'reason': 'not_in_call'});
      expect(share.end, OwnShareEnd.notInCall);
    });

    testWatching('tries a refused start again a bit later', (tester) async {
      share = watching.share('here')!;
      for (final code in ['slow_down', 'not_in_call']) {
        final before = groups.length;
        receive(id(), 'watch_refused', {'about': 'watch_start', 'code': code});
        expect(groups, hasLength(before));
        await tester.pump(const Duration(seconds: 5));
        expect(groups, hasLength(before + 1));
      }
      receive(id(), 'watch_refused', {
        'about': 'watch_start',
        'code': 'forbidden',
      });
      expect(share.end, OwnShareEnd.removed);
    });

    testWatching('goes on without a server, and catches up afterwards', (
      _,
    ) async {
      startWithBen();
      expect(share.maySend, isTrue);
      watching.reconnected();
      // Someone may have been removed in between.
      expect(share.maySend, isFalse);
      expect(host.sent.single, {
        'type': 'watch_resume',
        'group_id': id(),
        'epoch': 1,
        'confirmation_tag': base64Encode(Uint8List(2)),
      });
      receive(id(), 'watch_resumed', {'epoch': 1});
      list(commitNow: false);
      expect(share.maySend, isTrue);
    });

    testWatching('starts again when the server does not answer', (
      tester,
    ) async {
      startWithBen();
      watching.reconnected();
      await tester.pump(const Duration(seconds: 30));
      expect(groups, hasLength(2));
    });

    testWatching('starts without a device whose key turns out to be wrong', (
      _,
    ) async {
      start();
      offer(_cleo, 1, 3);
      list();
      commit({_cleo: 3});
      host.inCall[_cleo] = _key(8);
      watching.callChanged();
      expect(groups, hasLength(2));
      offer(_cleo, 2, 3);
      expect(groups.last.letInNow, isEmpty);
    });

    testWatching('says once that the picture uses a new key', (_) async {
      startWithBen();
      share.pictureUses(1);
      share.pictureUses(1);
      expect(host.sent.single['type'], 'watch_sending');
      expect(host.sent.single['epoch'], 1);
      share.pictureUses(0);
      expect(host.sent, hasLength(1));
    });

    group('switches its key', () {
      late List<int> used;
      void useKeys() {
        used = [];
        share.group!.giveKeysTo(
          MediaKeys(
            me: share.group!.nameOf(WatchTrack.picture),
            write: (_, _, _) async {},
            use: (slot) async => used.add(slot),
            onFailed: () {},
          ),
          WatchTrack.picture,
        );
      }

      testWatching('at once after taking someone out', (tester) async {
        startWithBen();
        useKeys();
        await tester.pump();
        list(takenOut: true);
        commit({_ben: 2});
        await tester.pump();
        expect(used, [1, 2]);
      });

      testWatching('otherwise once everyone is ready', (tester) async {
        startWithBen();
        useKeys();
        list();
        commit({_ben: 2});
        await tester.pump();
        expect(used, [1]);
        receive(id(), 'watch_everyone_ready', {'epoch': 2});
        await tester.pump();
        expect(used, [1, 2]);
        list();
        commit({_ben: 2});
        await tester.pump(const Duration(seconds: 2));
        expect(used, [1, 2, 3]);
        share.stop();
        await tester.pump();
      });
    });

    group('with a program of its own that sends the picture', () {
      late FakeKeyHolder part;

      Future<void> startWithPart(WidgetTester tester) async {
        startWithBen();
        part = FakeKeyHolder();
        final keys = MediaKeys(
          me: share.group!.nameOf(WatchTrack.picture),
          write: (_, _, _) async {},
          use: (_) async {},
          onFailed: () {},
        );
        share.group!.giveKeysTo(keys, WatchTrack.picture);
        unawaited(keys.lend(part, keys.me));
        await tester.pump();
        host.sent.clear();
        part.isFrozen = true;
      }

      testWatching('makes a new group once that has stopped', (tester) async {
        await startWithPart(tester);
        receive(id(), 'watch_ended', {'reason': 'gone'});
        expect(part.said.last, 'use null');
        expect((share.group, share.maySend), (null, false));
        watching.callChanged();
        await tester.pump(const Duration(milliseconds: 900));
        expect(host.sent, isEmpty);
        part.thaw();
        await tester.pump();
        expect(host.types, ['watch_start']);
        expect(share.group, isNotNull);
      });

      testWatching('makes none after the person stopped meanwhile', (
        tester,
      ) async {
        await startWithPart(tester);
        receive(id(), 'watch_ended', {'reason': 'gone'});
        share.stop();
        part.thaw();
        await tester.pump();
        expect(host.types, isNot(contains('watch_start')));
      });
    });

    testWatching('stopping tells the server and forgets everything', (_) async {
      startWithBen();
      final old = id();
      share.stop();
      expect(groups.single.isStopped, isTrue);
      expect(share.maySend, isFalse);
      expect(share.group, isNull);
      expect(host.sent.single, {'type': 'watch_leave', 'group_id': old});
      expect(watching.shared, isNull);
    });
  });

  const spot = PointerSpot(x: 0.25, y: 0.75, pressed: false);
  const dot = HeardPointing(isDot: true, rests: false, spot: spot);

  group('someone who lets others point', () {
    late SharedWatch share;
    String id() => share.group!.groupId;
    _Sharer keys() => groups.last;

    void commit(Map<String, int> viewers) {
      keys()
        ..isChanging = false
        ..next = [
          for (final MapEntry(key: identity, value: key) in viewers.entries)
            CallMember(
              identity: identity,
              deviceKey: Uint8List.fromList([key]),
            ),
        ];
      receive(id(), 'watch_commit', {
        'epoch': keys().now,
        'commit': _bytes,
        'proposals': <Object?>[],
      });
    }

    void proposals() {
      keys().isChanging = true;
      receive(id(), 'watch_proposals', {
        'epoch': keys().now,
        'proposals': [_bytes],
        'commit_now': false,
      });
    }

    void hear(HeardPointing? heard) {
      keys().hears = heard;
      receive(id(), 'watch_pointing', {'message': _bytes});
    }

    List<Map<String, Object?>> told() => [
      for (final one in host.sent)
        if (one['type'] == 'watch_let_point') one,
    ];

    void start({bool points = true}) {
      share = watching.share('here')!;
      receive(id(), 'watch_started');
      for (final (device, key) in [(_ben, 2), (_cleo, 3)]) {
        receive(id(), 'watch_offer', {
          'device': device,
          'key_package': base64Encode([key, key]),
          if (points) 'points': true,
        });
      }
      commit({_ben: 2, _cleo: 3});
      host.sent.clear();
    }

    testWatching('chooses one, and sees only what comes from the keys', (
      tester,
    ) async {
      start();
      // Nobody may at first, and nothing was said about it.
      hear(dot);
      expect(share.dot.value, isNull);
      expect(keys().said, isEmpty);
      share.letPoint(_ben);
      expect(share.pointer!.identity, _ben);
      expect(keys().said, [(_ben, false)]);
      expect(told().single, {
        'type': 'watch_let_point',
        'group_id': id(),
        'device': _ben,
        'message': base64Encode(Uint8List(6)),
      });
      // The library refuses whoever may not.
      hear(null);
      expect(share.dot.value, isNull);
      hear(dot);
      expect((share.dot.value!.x, share.dot.value!.y), (0.25, 0.75));
      await tester.pump(const Duration(milliseconds: 2999));
      expect(share.dot.value, isNotNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(share.dot.value, isNull);

      hear(dot);
      share.letPoint(_cleo);
      expect(share.dot.value, isNull);
      expect(keys().said.last, (_cleo, false));
      share.letPoint(null);
      expect(keys().said.last, (null, false));
      expect(told().last['device'], isNull);
      hear(dot);
      expect(share.dot.value, isNull);
    });

    testWatching('says it again in each epoch, and now and then', (
      tester,
    ) async {
      start();
      share.letPoint(_ben);
      await tester.pump(const Duration(seconds: 5));
      expect(keys().said, hasLength(2));
      // Nothing can be said while the group changes.
      proposals();
      await tester.pump(const Duration(seconds: 10));
      expect(keys().said, hasLength(2));
      commit({_ben: 2});
      expect(keys().said, hasLength(3));
      expect(keys().said.last, (_ben, false));
      // Ending it then reaches the server at once, and everyone else with the change.
      proposals();
      host.sent.clear();
      share.letPoint(null);
      expect(told().single['device'], isNull);
      expect(told().single['message'], isNull);
      commit({_ben: 2});
      expect(keys().said.last, (null, false));
      // After a lost connection too.
      final count = keys().said.length;
      watching.reconnected();
      receive(id(), 'watch_resumed');
      expect(keys().said, hasLength(count + 1));
    });

    testWatching('has nobody point while the picture is covered', (_) async {
      start();
      share.letPoint(_ben);
      hear(dot);
      share.restPointing(rests: true);
      expect(share.dot.value, isNull);
      expect(keys().said.last, (_ben, true));
      // The server lets nothing through either.
      expect(told().last['device'], isNull);
      commit({_ben: 2});
      expect(keys().said.last, (_ben, true));
      share.restPointing(rests: false);
      expect(keys().said.last, (_ben, false));
      expect(told().last['device'], _ben);
    });

    testWatching('hears when they give it back, leave or are taken out', (
      _,
    ) async {
      start();
      share.letPoint(_ben);
      hear(const HeardPointing(isDot: true, rests: false));
      expect(share.pointer, isNull);
      expect(share.lostPointer, isNull);
      expect(keys().said.last, (null, false));

      share.letPoint(_cleo);
      commit({_ben: 2});
      expect(share.pointer, isNull);
      expect(share.lostPointer!.identity, _cleo);
      // It doesn't come back with them.
      commit({_ben: 2, _cleo: 3});
      expect(share.pointer, isNull);
      // The same device with another key is not the one that was chosen.
      share.letPoint(_ben);
      expect(share.lostPointer, isNull);
      commit({_ben: 9, _cleo: 3});
      expect(share.pointer, isNull);

      share.letPoint(_cleo);
      share.takeOut('cleo');
      expect(share.pointer, isNull);
      expect(share.lostPointer, isNull);
      expect(told().last['device'], isNull);
      share.letPoint(_cleo);
      expect(share.pointer, isNull);
    });

    testWatching('can not choose an app that is too old', (_) async {
      start(points: false);
      expect(share.canPoint(_ben), isFalse);
      share.letPoint(_ben);
      expect(share.pointer, isNull);
    });

    testWatching('chooses anew in each share', (_) async {
      start();
      share.letPoint(_ben);
      share.stop();
      expect(share.pointer, isNull);
      start();
      expect(share.pointer, isNull);
      expect(keys().said, isEmpty);
    });
  });

  group('someone who may point', () {
    late Watch watch;
    _Viewer keys() => joined.last;

    void may(String? who, {bool rests = false}) {
      keys().hears = HeardPointing(isDot: false, who: who, rests: rests);
      receive('g', 'watch_pointing', {'message': _bytes});
    }

    void open() {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      receive('g', 'watch_welcome', {
        'epoch': 4,
        'confirmation_tag': _bytes,
        'welcome': _bytes,
        'sharer': _ben,
        'server_key': base64Encode(_serverKey),
      });
      host.sent.clear();
    }

    testWatching('sends nothing before they start', (tester) async {
      open();
      const here = PointedDot(0.5, 0.5);
      watch.startPointing();
      watch.point(here);
      expect(watch.turn, PointingTurn.none);
      may(_me);
      expect(watch.turn, PointingTurn.offered);
      expect(watch.pointer!.identity, _me);
      watch.point(here);
      expect(keys().pointed, isEmpty);
      expect(host.sent, isEmpty);
      watch.startPointing();
      watch.point(here);
      expect(keys().pointed.single!.x, 0.5);
      expect(host.sent.single, {
        'type': 'watch_point',
        'group_id': 'g',
        'message': base64Encode(Uint8List(7)),
      });
      // They see their own dot at once.
      expect(watch.dot.value, here);
    });

    testWatching('sends 20 places a second at most, and never loses a click', (
      tester,
    ) async {
      open();
      may(_me);
      watch.startPointing();
      for (var i = 0; i < 100; i++) {
        watch.point(PointedDot(i / 100, 0, isPressed: i == 41));
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.pump(const Duration(milliseconds: 50));
      expect(keys().pointed.length, inInclusiveRange(18, 22));
      expect(keys().pointed.last!.x, 0.99);
      expect(keys().pointed.where((one) => one!.pressed), hasLength(1));
    });

    testWatching('waits while the picture is covered, and goes on', (_) async {
      open();
      may(_me);
      watch
        ..startPointing()
        ..point(const PointedDot(0, 0));
      may(_me, rests: true);
      expect(watch.turn, PointingTurn.resting);
      expect(watch.dot.value, isNull);
      watch.point(const PointedDot(1, 1));
      expect(keys().pointed, hasLength(1));
      may(_me);
      expect(watch.turn, PointingTurn.on);
    });

    testWatching('hears that it is over, and who is next', (tester) async {
      open();
      may(_me);
      watch.startPointing();
      may(null);
      expect(watch.turn, PointingTurn.ended);
      await tester.pump(const Duration(seconds: 10));
      expect(watch.turn, PointingTurn.none);
      may(_me);
      // It does not go on by itself.
      expect(watch.turn, PointingTurn.offered);
      may(_cleo);
      expect(watch.turn, PointingTurn.passedOn);
      expect(watch.pointer!.identity, _cleo);
      watch.stopPointing();
      expect(watch.turn, PointingTurn.none);
      expect(keys().pointed, isEmpty);
      // Someone else's dot.
      keys().hears = dot;
      receive('g', 'watch_pointing', {'message': _bytes});
      expect(watch.dot.value!.x, 0.25);
    });

    testWatching('gives it back until the sharer knows', (tester) async {
      open();
      may(_me);
      watch
        ..startPointing()
        ..stopPointing();
      expect(watch.turn, PointingTurn.none);
      expect(keys().pointed, [null]);
      // The sharer said this before they heard of it.
      may(_me);
      expect(watch.turn, PointingTurn.none);
      expect(keys().pointed, [null]);
      await tester.pump(const Duration(seconds: 5));
      may(_me);
      expect(keys().pointed, [null, null]);
      may(null);
      expect(watch.turn, PointingTurn.none);
      may(_me);
      expect(watch.turn, PointingTurn.offered);
    });

    testWatching('stops when the sharer is not heard any more', (tester) async {
      open();
      may(_me);
      watch.startPointing();
      await tester.pump(const Duration(seconds: 14));
      may(_me);
      await tester.pump(const Duration(seconds: 14));
      expect(watch.turn, PointingTurn.on);
      await tester.pump(const Duration(seconds: 1));
      expect(watch.turn, PointingTurn.ended);
      // The keys would still take one.
      keys().hears = dot;
      receive('g', 'watch_pointing', {'message': _bytes});
      expect(watch.dot.value, isNull);
    });
  });

  group('someone who watches', () {
    late Watch watch;

    void welcome({String sharer = _ben, List<int>? serverKey}) =>
        receive('g', 'watch_welcome', {
          'epoch': 4,
          'confirmation_tag': _bytes,
          'welcome': _bytes,
          'sharer': sharer,
          'server_key': base64Encode(serverKey ?? _serverKey),
        });

    void commit({int? epoch}) => receive('g', 'watch_commit', {
      'epoch': epoch ?? joined.last.now,
      'commit': _bytes,
      'proposals': <Object?>[],
    });

    void open() {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      welcome();
      host.sent.clear();
    }

    testWatching('asks, joins, and gets the picture once it has the key', (
      tester,
    ) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      expect(watch.phase, WatchPhase.checking);
      expect(host.sent.single, {
        'type': 'watch_ask',
        'group_id': 'g',
        'key_package': base64Encode(Uint8List(3)),
        'points': true,
      });
      welcome();
      expect(watch.phase, WatchPhase.watching);
      expect(watch.sharer!.trust, WatchTrust.known);
      expect(watch.viewers.map((one) => one.identity), [_me, _cleo]);
      expect(host.types, ['watch_ask', 'watch_ready']);
      expect(watch.mayReceive, isFalse);
      receive('g', 'watch_sending', {'epoch': 4});
      expect(watch.mayReceive, isTrue);
      commit();
      expect(host.sent.last, {
        'type': 'watch_ready',
        'group_id': 'g',
        'epoch': 5,
      });
      expect(watch.mayReceive, isTrue);
    });

    testWatching('gets the picture after 3 seconds at the latest', (
      tester,
    ) async {
      open();
      await tester.pump(const Duration(seconds: 3));
      expect(watch.mayReceive, isTrue);
    });

    testWatching('is not available if nobody lets it in', (tester) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      await tester.pump(const Duration(seconds: 10));
      expect(watch.phase, WatchPhase.ended);
      expect(watch.end, WatchEnd.notAvailable);
      expect(host.types.last, 'watch_leave');
      expect(host.devices.single.isDisposed, isTrue);
      expect(watching.watches, isEmpty);
    });

    testWatching('refuses a share of anyone but the chosen person', (_) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      welcome(sharer: _cleo);
      expect(watch.end, WatchEnd.notPrivate);
      expect(joined, isEmpty);
      expect(host.types.last, 'watch_leave');
    });

    testWatching('refuses a group of another server than the call', (_) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      welcome(serverKey: [8]);
      expect(watch.end, WatchEnd.notPrivate);
    });

    testWatching('watches without being in a call', (_) async {
      host
        ..serverKey = null
        ..inCall.clear();
      open();
      expect(watch.phase, WatchPhase.watching);
      expect(watch.sharer!.trust, WatchTrust.notCompared);
    });

    testWatching('refuses a sharer with another key than in the call', (
      _,
    ) async {
      host.inCall[_ben] = _key(7);
      open();
      expect(watch.end, WatchEnd.notPrivate);
      expect(joined.single.isStopped, isTrue);
    });

    testWatching('stops when the call shows that the sharer is false', (
      _,
    ) async {
      open();
      host.inCall[_ben] = _key(7);
      watching.callChanged();
      expect(watch.end, WatchEnd.notPrivate);
    });

    testWatching('asks before it shows a sharer with a warning', (
      tester,
    ) async {
      host.inCall.clear();
      host.trusted[('ben', _key(2))] = WatchTrust.warned;
      open();
      receive('g', 'watch_sending', {'epoch': 4});
      expect(watch.phase, WatchPhase.asking);
      expect(watch.mayReceive, isFalse);
      watch.accept();
      expect(watch.phase, WatchPhase.watching);
      expect(watch.mayReceive, isTrue);
      commit();
      expect(watch.phase, WatchPhase.watching);
    });

    testWatching('refuses a group that the sharer did not make', (_) async {
      refusesWelcome = CallKeyError.brokenRule;
      open();
      expect(watch.end, WatchEnd.notPrivate);
    });

    testWatching('asks again when it can not follow, with a new key package', (
      tester,
    ) async {
      open();
      joined.last.refusesCommit = CallKeyError.missingProposal;
      commit();
      expect(watch.phase, WatchPhase.reconnecting);
      expect(watch.mayReceive, isFalse);
      expect(joined.single.isStopped, isTrue);
      // Its place there is gone, so nothing old may be used.
      expect(host.devices.first.isDisposed, isTrue);
      expect(host.types, ['watch_ask']);
      commit(epoch: 4);
      welcome();
      expect(watch.phase, WatchPhase.watching);
    });

    testWatching('says which newer formats this device can play', (_) async {
      host.playableFormats = {ShareFormat.av1};
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      expect(host.sent.single['formats'], ['av1']);
    });

    testWatching('asks again without a format that it could not play', (
      _,
    ) async {
      host.playableFormats = {ShareFormat.av1};
      open();
      // This one was not said to be playable, so asking again would change nothing.
      watch.cannotPlay(ShareFormat.h265);
      expect(host.sent, isEmpty);
      watch.cannotPlay(ShareFormat.av1);
      expect(watch.mayReceive, isFalse);
      expect(host.sent.single['type'], 'watch_ask');
      expect(host.sent.single, isNot(contains('formats')));
      welcome();
      expect(watch.phase, WatchPhase.watching);
      host.sent.clear();
      watch.cannotPlay(ShareFormat.av1);
      expect(host.sent, isEmpty);
    });

    testWatching(
      'tries a format again in the next share, if it played before',
      (_) async {
        host.playableFormats = {ShareFormat.av1};
        open();
        watch.cannotPlay(ShareFormat.av1, hasPlayed: true);
        expect(host.sent.single, isNot(contains('formats')));
        welcome();
        host.sent.clear();
        // It counts for as long as the person watches this share.
        joined.last.result = CommitResult.outOfStep;
        commit();
        expect(host.sent.single['type'], 'watch_ask');
        expect(host.sent.single, isNot(contains('formats')));
        watch.stop();
        host.sent.clear();
        watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
        expect(host.sent.single['formats'], ['av1']);
      },
    );

    testWatching(
      'gets H.264 when H.265 is blocked, before or after it played',
      (_) async {
        for (final hasPlayed in [true, false]) {
          host.playableFormats = {ShareFormat.h265};
          open();
          watch.cannotPlay(ShareFormat.h265, hasPlayed: hasPlayed);
          expect(host.sent.single['type'], 'watch_ask');
          expect(host.sent.single, isNot(contains('formats')));
          // After it played, it may be tried again in the next share.
          expect(host.failed, hasPlayed ? isEmpty : [ShareFormat.h265]);
          watch.stop();
          host.sent.clear();
        }
      },
    );

    testWatching('asks again at once when a format that it named goes off', (
      _,
    ) async {
      host.playableFormats = {ShareFormat.h265, ShareFormat.av1};
      open();
      host.playableFormats = {ShareFormat.av1};
      watching.formatsChanged();
      expect(host.sent.single['type'], 'watch_ask');
      expect(host.sent.single['formats'], ['av1']);
      // It may be turned on again.
      expect(host.failed, isEmpty);
      // Neither that nor the next change disturbs the picture.
      host.playableFormats = {ShareFormat.h265, ShareFormat.av1};
      watching.formatsChanged();
      host.playableFormats = {ShareFormat.av1};
      watching.formatsChanged();
      expect(host.sent, hasLength(1));
    });

    testWatching('gives up after asking 3 times again in a minute', (_) async {
      open();
      for (var i = 0; i < 4; i++) {
        joined.last.result = CommitResult.outOfStep;
        commit();
        if (i < 3) welcome();
      }
      expect(joined, hasLength(4));
      expect(watch.end, WatchEnd.notAvailable);
    });

    testWatching('moves to the new group of that person', (tester) async {
      host.groups['ben'] = ['g', 'other share'];
      open();
      receive('g', 'watch_ended', {'reason': 'gone'});
      expect(watch.phase, WatchPhase.reconnecting);
      // Presence can be a moment behind.
      expect(host.sent, isEmpty);
      host.groups['ben'] = ['new', 'other share'];
      watching.sharesChanged();
      expect(host.sent.single['type'], 'watch_ask');
      expect(host.sent.single['group_id'], 'new');
    });

    testWatching('asks the same group again if it goes on', (tester) async {
      open();
      receive('g', 'watch_ended', {'reason': 'gone'});
      await tester.pump(const Duration(seconds: 2));
      expect(host.sent.single['group_id'], 'g');
      welcome();
      expect(watch.phase, WatchPhase.watching);
    });

    testWatching('gives up without a new group', (tester) async {
      open();
      host.groups['ben'] = [];
      receive('g', 'watch_ended', {'reason': 'gone'});
      await tester.pump(const Duration(seconds: 10));
      expect(watch.end, WatchEnd.notAvailable);
    });

    for (final (reason, end) in [
      ('over', WatchEnd.over),
      ('full', WatchEnd.full),
      ('taken_out', WatchEnd.takenOut),
      ('removed', WatchEnd.removed),
      ('something new', WatchEnd.removed),
    ]) {
      testWatching('says why it ended: $reason', (_) async {
        open();
        receive('g', 'watch_ended', {'reason': reason});
        expect(watch.end, end);
        expect(joined.single.isStopped, isTrue);
        expect(host.sent, isEmpty);
      });
    }

    testWatching('can watch only so many', (_) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      receive('g', 'watch_refused', {'about': 'watch_ask', 'code': 'full'});
      expect(watch.end, WatchEnd.tooMany);
    });

    testWatching('tries a refused question again a bit later', (tester) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      receive('g', 'watch_refused', {
        'about': 'watch_ask',
        'code': 'slow_down',
      });
      expect(host.sent, hasLength(1));
      await tester.pump(const Duration(seconds: 5));
      expect(host.types, ['watch_ask', 'watch_ask']);
    });

    testWatching('goes on without a server, and catches up afterwards', (
      tester,
    ) async {
      open();
      receive('g', 'watch_sending', {'epoch': 4});
      watching.reconnected();
      expect(host.types, ['watch_resume']);
      expect(watch.phase, WatchPhase.watching);
      expect(watch.mayReceive, isTrue);
      receive('g', 'watch_resumed', {'epoch': 4});
      await tester.pump(const Duration(seconds: 30));
      expect(watch.phase, WatchPhase.watching);
    });

    testWatching('asks again after a lost connection if it was still asking', (
      _,
    ) async {
      watch = watching.watch(channelId: 'here', userId: 'ben', groupId: 'g')!;
      watching.reconnected();
      expect(host.types, ['watch_ask', 'watch_ask']);
    });

    testWatching('stopping leaves the group', (_) async {
      open();
      watch.stop();
      expect(joined.single.isStopped, isTrue);
      expect(host.sent.single, {'type': 'watch_leave', 'group_id': 'g'});
      expect(watching.watches, isEmpty);
    });

    testWatching('never opens a share twice, or our own', (_) async {
      open();
      expect(
        watching.watch(channelId: 'here', userId: 'cleo', groupId: 'g'),
        isNull,
      );
      final share = watching.share('here')!;
      expect(
        watching.watch(
          channelId: 'here',
          userId: 'ben',
          groupId: share.group!.groupId,
        ),
        isNull,
      );
    });
  });

  group('a terminal', () {
    late SharedWatch share;
    String id() => share.group!.groupId;

    void offer(String device, int package, int key) =>
        receive(id(), 'watch_offer', {
          'device': device,
          'key_package': base64Encode([package, key]),
        });

    void commit(Map<String, int> viewers) {
      groups.last.next = [
        for (final MapEntry(key: identity, value: key) in viewers.entries)
          CallMember(identity: identity, deviceKey: Uint8List.fromList([key])),
      ];
      receive(id(), 'watch_commit', {
        'epoch': groups.last.now,
        'commit': _bytes,
        'proposals': <Object?>[],
      });
    }

    void testTerminal(String name, Future<void> Function(WidgetTester) body) =>
        testWatching(name, body, isForTerminals: true);

    void start() {
      share = watching.share('here')!;
      expect(host.sent.single['type'], 'watch_start_terminal');
      receive(id(), 'watch_started');
      host.sent.clear();
    }

    testTerminal('lets in only who is in the call, with the same key', (
      _,
    ) async {
      host.trusted[('cleo', _key(3))] = WatchTrust.known;
      start();
      offer(_cleo, 3, 3);
      offer(_ben, 1, 7);
      expect(groups.single.letInNow, isEmpty);
      expect(share.questions, isEmpty);
      // Their app was ahead of the group of the call.
      host.inCall[_cleo] = _key(3);
      watching.callChanged();
      expect(groups.single.letInNow, [3]);
    });

    testTerminal('seals nothing while someone from outside is in the group', (
      tester,
    ) async {
      start();
      expect(share.sealPicture(Uint8List(1)), isNull);
      commit({_ben: 2});
      expect(share.sealPicture(Uint8List(1)), [1]);
      expect(share.sealPause(), [2]);
      host.inCall.remove(_ben);
      watching.callChanged();
      expect(share.maySend, isFalse);
      expect(share.sealPicture(Uint8List(1)), isNull);
      expect(share.sealPause(), isNull);
      // The server has 10 seconds to take them out.
      final before = id();
      await tester.pump(const Duration(seconds: 9));
      expect(id(), before);
      await tester.pump(const Duration(seconds: 2));
      expect(id(), isNot(before));
    });

    testTerminal('seals nothing while the group is about to change', (_) async {
      start();
      commit({_ben: 2});
      groups.single.refusesToSeal = true;
      expect(share.sealPicture(Uint8List(1)), isNull);
    });

    testTerminal('says so when the server has no answer', (tester) async {
      share = watching.share('here')!;
      await tester.pump(const Duration(seconds: 11));
      expect(share.end, OwnShareEnd.noAnswer);
    });

    testTerminal('goes on for as long as it likes after an answer', (
      tester,
    ) async {
      start();
      await tester.pump(const Duration(minutes: 1));
      expect(share.end, isNull);
      receive(id(), 'watch_ended', {'reason': 'not_in_call'});
      expect(share.end, OwnShareEnd.notInCall);
    });

    testTerminal('is tried again when the server is not ready for it', (
      tester,
    ) async {
      share = watching.share('here')!;
      receive(id(), 'watch_refused', {
        'about': 'watch_start_terminal',
        'code': 'not_in_call',
      });
      host.sent.clear();
      await tester.pump(const Duration(seconds: 6));
      expect(host.sent.single['type'], 'watch_start_terminal');
    });

    testTerminal('is only opened if who shares is in the call', (_) async {
      host
        ..inCall.remove(_ben)
        ..trusted[('ben', _key(2))] = WatchTrust.known;
      final watch = watching.watch(
        channelId: 'here',
        userId: 'ben',
        groupId: 'g',
      )!;
      final message = Uint8List(1);
      expect(watch.open(message), isNull);
      receive('g', 'watch_welcome', {
        'sharer': _ben,
        'server_key': base64Encode(_serverKey),
        'epoch': 4,
        'confirmation_tag': _bytes,
        'welcome': _bytes,
      });
      expect(watch.phase, WatchPhase.checking);
      expect(watch.open(message), isNull);
      host.inCall[_ben] = _key(2);
      watching.callChanged();
      expect(watch.open(message)!.kind, TerminalNewsKind.paused);
      host.inCall[_ben] = _key(8);
      watching.callChanged();
      expect(watch.end, WatchEnd.notPrivate);
      expect(watch.open(message), isNull);
    });

    testTerminal('says that only the call can watch', (_) async {
      final watch = watching.watch(
        channelId: 'here',
        userId: 'ben',
        groupId: 'g',
      )!;
      receive('g', 'watch_ended', {'reason': 'not_in_call'});
      expect(watch.end, WatchEnd.notInCall);
    });
  });

  testWatching('ignores what it can not read', (_) async {
    watching.share('here');
    watching.receive({'type': 'watch_offer', 'group_id': 7});
    watching.receive({'type': 'watch_started'});
    receive(watching.shared!.group!.groupId, 'watch_offer', {'device': 1});
    expect(host.types, ['watch_start']);
    expect(changes, greaterThan(0));
  });
}
