// The app's half of watching a share against a real Null9 server, without a picture. The
// README says how to run it. The numbers in the names are those of "How it is tested" in
// docs/watch-keys.md.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show Room;
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/pointing.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_agreement.dart';

import 'plain_connection.dart';
import 'test_server.dart';

/// One person with a real connection and real keys, who may be in the call.
class _Person implements WatchHost {
  _Person(this.server, this.me) {
    watching = WatchAgreement(host: this, onChanged: _changed);
    server.others.listen((message) {
      if (message['type'] == 'presence') {
        final calls = message['calls'] as Map<String, Object?>? ?? const {};
        _presence = calls[server.channelId] as Map<String, Object?>? ?? {};
        watching.sharesChanged();
      }
      heard.add('${message['type']}');
      final changed = change?.call(message) ?? message;
      watching.receive(changed);
    });
    server.reconnections.listen((_) => watching.reconnected());
  }

  final TestPerson server;
  final String me;
  @override
  String get identity => me;
  late final CallDevice device = CallDevice(identity: me);
  late final WatchAgreement watching;
  KeyAgreement? call;
  final heard = <String>[];
  Map<String, Object?> _presence = const {};

  /// Acts as a changed server.
  Map<String, Object?> Function(Map<String, Object?> message)? change;

  /// What the media library would have, by the name of the key and the slot.
  final slots = <(String, int), Uint8List>{};

  /// The slot that our own picture uses.
  int? sending;
  WatchGroup? _seen;

  void _changed() {
    final group = watching.shared?.group ?? watch?.group;
    if (group == null || group == _seen) return;
    _seen = group;
    late final MediaKeys keys;
    keys = MediaKeys(
      me: group.nameOf(WatchTrack.picture),
      write: (place, slot, key) async =>
          slots[(place, slot)] = Uint8List.fromList(key),
      use: (slot) async {
        sending = slot;
        final epoch = group.epoch;
        if (epoch != null && epoch % 16 == slot) {
          watching.shared?.pictureUses(epoch);
        }
      },
      onFailed: () => fail('A key was refused'),
    );
    group.giveKeysTo(keys, WatchTrack.picture);
  }

  /// The server lists only shares of people who are connected to the media server.
  Room? room;

  Future<void> join() async {
    final access = await server.access();
    room = Room();
    await room!.connect(
      access.server,
      access.token,
      connectOptions: plainConnection,
    );
    call = await server.joinKeysOnly(device.forCall());
    await _until('they are in the call', () => call!.phase == KeyPhase.ready);
    watching.callChanged();
  }

  String get id => server.id;
  SharedWatch get share => watching.shared!;
  Watch? watch;

  Watch open(_Person sharer) => watch = watching.watch(
    channelId: server.channelId,
    userId: sharer.id,
    groupId: sharer.share.group!.groupId,
  )!;

  /// The key that opens the picture of [sharer] now, if this person has it.
  bool canOpen(_Person sharer) {
    final slot = sharer.sending;
    final name = sharer.watching.shared?.group?.nameOf(WatchTrack.picture);
    if (slot == null || name == null) return false;
    final key = sharer.slots[(name, slot)];
    return key != null && '${slots[(name, slot)]}' == '$key';
  }

  Set<String> get viewers => {
    for (final viewer in watching.shared?.viewers ?? watch!.viewers)
      viewer.identity,
  };

  @override
  List<int>? get serverKey =>
      call?.phase == KeyPhase.ready ? _serverKeys[server.channelId] : null;
  @override
  String? keyInCall(String identity) {
    for (final member in call?.members ?? const <CallMember>[]) {
      if (member.identity == identity) return base64Encode(member.deviceKey);
    }
    return null;
  }

  @override
  WatchTrust trustOf(String userId, String deviceKey) => WatchTrust.notCompared;
  @override
  Iterable<String> sharesOf(String channelId, String userId) => [
    ...((_presence[userId] as Map<String, Object?>?)?['watch_groups']
                as List<Object?>? ??
            const [])
        .cast<String>(),
  ];
  @override
  CallDevice newDevice() => device.forCall();
  @override
  Set<ShareFormat> playableFormats = const {};
  @override
  void cannotPlay(ShareFormat format) =>
      playableFormats = playableFormats.difference({format});
  @override
  void send(Map<String, Object?> message) => server.send(message);
}

/// The server's key in each call, as it told the first person there.
final _serverKeys = <String, List<int>>{};

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late TestCall call;
  late List<_Person> people;

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Calls also work without a service that knows the network.
    LiveKitCallService();
    await loadCallKeyLibrary();
  });
  setUp(() async {
    people = [];
    call = await TestCall.create();
  });
  tearDown(() async {
    for (final one in people) {
      one.watching.close();
      one.call?.leave();
      await one.room?.disconnect();
      await one.room?.dispose();
      await one.server.disconnect();
    }
  });

  Future<_Person> person({bool isInCall = false}) async {
    final server = await call.person();
    server.messages.listen((message) {
      if (message['server_key'] case final String key) {
        _serverKeys[server.channelId] = base64Decode(key);
      }
    });
    final one = _Person(server, (await server.access()).identity);
    people.add(one);
    if (isInCall) await one.join();
    return one;
  }

  Future<_Person> sharer() async {
    final one = await person(isInCall: true);
    one.watching.share(call.channel);
    await _until(
      'the server has the share',
      () => one.heard.contains('watch_started'),
    );
    return one;
  }

  test('people in the call and outside it are on the same list', () async {
    final ana = await sharer();
    final ben = await person(isInCall: true);
    final cleo = await person();
    ben.open(ana);
    cleo.open(ana);
    await _until(
      'both can open it',
      () => ben.canOpen(ana) && cleo.canOpen(ana),
    );
    await _until('all see one list', () => cleo.viewers.length == 2);
    expect(ana.viewers, {ben.me, cleo.me});
    expect(ben.viewers, ana.viewers);
    expect(ana.share.maySend, isTrue);
    expect(cleo.watch!.sharer!.identity, ana.me);
    expect(ben.watch!.sharer!.trust, WatchTrust.known);
    expect(ana.share.personCode(cleo.me), cleo.watch!.personCode(ana.me));
    await _until('they get the picture', () => cleo.watch!.mayReceive);
    // Watching never puts anyone in the call.
    expect(ana.call!.members, hasLength(2));
  });

  test(
    '5: someone who left or was taken out can not open what follows',
    () async {
      final ana = await sharer();
      final ben = await person(isInCall: true);
      final cleo = await person();
      ben.open(ana);
      cleo.open(ana);
      await _until(
        'both can open it',
        () => ben.canOpen(ana) && cleo.canOpen(ana),
      );
      ana.share.takeOut(cleo.id);
      expect(ana.share.maySend, isFalse);
      await _until('she is told', () => cleo.watch!.end != null);
      expect(cleo.watch!.end, WatchEnd.takenOut);
      await _until('it goes on', () => ana.share.maySend && ben.canOpen(ana));
      expect(cleo.canOpen(ana), isFalse);
      expect(ana.viewers, {ben.me});
      // Asking again does not help.
      cleo.open(ana);
      await _until('she is told again', () => cleo.watch!.end != null);
      expect(cleo.watch!.end, WatchEnd.takenOut);

      ben.watch!.stop();
      await _until('nobody is left', () => ana.viewers.isEmpty);
      expect(ana.share.maySend, isFalse);
      expect(ben.canOpen(ana), isFalse);
    },
  );

  test('someone who is kicked can not open what follows', () async {
    final ana = await sharer();
    final ben = await person(isInCall: true);
    final cleo = await person();
    ben.open(ana);
    cleo.open(ana);
    await _until(
      'both can open it',
      () => ben.canOpen(ana) && cleo.canOpen(ana),
    );
    await call.remove(cleo.server);
    await _until('she is out', () => ana.viewers.length == 1);
    await _until('ben goes on', () => ben.canOpen(ana));
    expect(cleo.canOpen(ana), isFalse);
    expect(cleo.watch!.end, isNotNull);
  });

  test(
    '3: a changed server can not pass off a device as one in the call',
    () async {
      final ana = await sharer();
      final ben = await person(isInCall: true);
      await _until('ana knows ben', () => ana.keyInCall(ben.me) != null);
      final false_ = CallDevice(identity: ben.me);
      ana.change = (message) => message['type'] == 'watch_offer'
          ? {...message, 'key_package': base64Encode(false_.keyPackage())}
          : message;
      ben.open(ana);
      await _until('ana was asked', () => ana.heard.contains('watch_offer'));
      await _until('ben gives up', () => ben.watch!.end != null);
      expect(ben.watch!.end, WatchEnd.notAvailable);
      expect(ana.viewers, isEmpty);
      false_.dispose();
    },
  );

  test('a lost connection does not end a share', () async {
    final ana = await sharer();
    final ben = await person(isInCall: true);
    ben.open(ana);
    await _until('ben can open it', () => ben.canOpen(ana));
    await ana.server.disconnect();
    expect(ana.share.maySend, isTrue);
    final group = ana.share.group;
    ana.heard.clear();
    await ana.server.connect();
    ana.call!.reconnected();
    await _until('ana is back', () => ana.heard.contains('watch_resumed'));
    await _until('it goes on', () => ana.share.maySend);
    expect(ana.share.group, group);
    final cleo = await person();
    cleo.open(ana);
    await _until('someone new can watch', () => cleo.canOpen(ana));
  });

  test('viewers follow the person who shares to a new group', () async {
    final ana = await sharer();
    final cleo = await person();
    cleo.open(ana);
    await _until('cleo can open it', () => cleo.canOpen(ana));
    final old = ana.share.group!.groupId;
    // As if the server had lost it, as after a restart.
    ana.watching.receive({
      'type': 'watch_ended',
      'group_id': old,
      'reason': 'gone',
    });
    expect(ana.share.group!.groupId, isNot(old));
    await _until('cleo can open the new one', () => cleo.canOpen(ana));
    expect(cleo.watch!.end, isNull);
  });

  test('only the chosen viewer points, and at once', () async {
    final ana = await sharer();
    final ben = await person(isInCall: true);
    final cleo = await person();
    ben.open(ana);
    cleo.open(ana);
    await _until(
      'both can open it',
      () => ben.canOpen(ana) && cleo.canOpen(ana),
    );
    await _until(
      'both could point',
      () => ana.share.canPoint(ben.me) && ana.share.canPoint(cleo.me),
    );
    ana.share.letPoint(cleo.me);
    await _until(
      'cleo may point, and ben knows',
      () =>
          cleo.watch!.turn == PointingTurn.offered &&
          ben.watch!.pointer?.identity == cleo.me,
    );
    expect(ben.watch!.turn, PointingTurn.none);
    cleo.watch!.startPointing();

    Future<List<int>> delays(DotOnShare dot) async {
      final took = <int>[];
      for (var i = 0; i < 40; i++) {
        final clock = Stopwatch()..start();
        final seen = Completer<void>();
        void onDot() {
          if (dot.value case final spot? when (spot.x - i / 40).abs() < 0.001) {
            if (!seen.isCompleted) seen.complete();
          }
        }

        dot.addListener(onDot);
        cleo.watch!.point(PointedDot(i / 40, 0.7));
        await seen.future.timeout(const Duration(seconds: 5));
        took.add(clock.elapsedMilliseconds);
        dot.removeListener(onDot);
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      return took..sort();
    }

    for (final (who, dot) in [
      ('the one who shares', ana.share.dot),
      ('another viewer', ben.watch!.dot),
    ]) {
      final took = await delays(dot);
      // ignore: avoid_print
      print('Dot at $who: median ${took[20]} ms, longest ${took.last} ms');
      expect(took.last, lessThan(200));
    }
    expect(ana.share.dot.value!.y, closeTo(0.7, 0.001));

    Future<void> nothingArrives(_Person from) async {
      for (final dot in [ana.share.dot, ben.watch!.dot, cleo.watch!.dot]) {
        dot.clear();
      }
      from.watch!.startPointing();
      for (var i = 0; i < 5; i++) {
        from.watch!.point(PointedDot(i / 5, 0.1));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      for (final dot in [ana.share.dot, ben.watch!.dot, cleo.watch!.dot]) {
        expect(dot.value, isNull);
      }
    }

    await nothingArrives(ben);
    // As while the pause card is on.
    ana.share.restPointing(rests: true);
    await nothingArrives(cleo);
    await _until('cleo knows', () => cleo.watch!.turn == PointingTurn.resting);
    ana.share.restPointing(rests: false);
    await _until(
      'cleo points again',
      () => cleo.watch!.turn == PointingTurn.on,
    );
    expect(await delays(ana.share.dot), hasLength(40));
    ana.share.letPoint(null);
    await nothingArrives(cleo);
    await _until('it is over', () => cleo.watch!.turn == PointingTurn.ended);
  });

  test('the share ends for everyone', () async {
    final ana = await sharer();
    final cleo = await person();
    cleo.open(ana);
    await _until('cleo can open it', () => cleo.canOpen(ana));
    ana.share.stop();
    await _until('cleo is told', () => cleo.watch!.end != null);
    expect(cleo.watch!.end, WatchEnd.over);
  });
}
