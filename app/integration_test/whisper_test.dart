// Whispers in real calls: a real Null9 server, a real media server and real sound. The
// README says how to run it. The numbers in the names are those of "How it is tested" in
// docs/whisper-keys.md. The keys themselves are attacked in call-keys/tests/whisper.rs.
// The server limits how fast people can sign up, so a test may have to wait.
// The tests act as a changed media server by changing what the kit was told.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as wire;
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/loudness.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/readable.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';

import 'test_server.dart';

Future<void> _until(
  String what,
  bool Function() isTrue, {
  int seconds = 20,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _wait(int milliseconds) =>
    Future.delayed(Duration(milliseconds: milliseconds));

/// Acts as a media server that calls a track [name], and that says nothing about it
/// afterwards. The person must not be receiving it now.
RemoteTrackPublication _renamed(RemoteTrackPublication old, String name) {
  final info = wire.TrackInfo.fromBuffer(old.latestInfo!.writeToBuffer())
    ..name = name;
  final person = old.participant;
  final changed = RemoteTrackPublication<RemoteTrack>(
    participant: person,
    info: info,
    track: null,
  );
  person.trackPublications[old.sid] = changed;
  return changed;
}

/// What a receiver got so far.
typedef _Got = ({num packets, num decoded, num energy});

class _Person {
  _Person(this.server);

  final TestPerson server;
  final app = LiveKitCallService();

  /// Whether the microphone and a whisper were ever open together.
  bool hasMixed = false;

  Future<void> join() async {
    app.state.addListener(() {
      final state = app.state.value;
      hasMixed |=
          state.isMicrophoneOpen &&
          (state.whispers.isHeard || state.aside != null);
    });
    await app.join(await server.access());
  }

  String get id => server.id;
  CallWhispers get whispers => app.state.value.whispers;

  /// Whether those whom they stepped aside with hear them.
  bool get isAside => app.state.value.aside?.isOpen ?? false;

  bool isInCallWith(int others) {
    final state = app.state.value;
    return state.phase == CallPhase.inCall &&
        state.isPrivate &&
        state.people.length == others + 1 &&
        state.people.every((person) => person.isEncrypted);
  }

  Future<void> aimAt(Set<String>? people, {String? channel}) =>
      app.setWhisperTargets([
        WhisperTarget(
          keyId: 'k',
          channelId: channel ?? server.channelId,
          people: people,
        ),
      ]);

  bool get isReady =>
      whispers.sent.isNotEmpty && whispers.sent.every((one) => one.isReady);

  /// Everything that [speaker] sends to this person's media server.
  Iterable<RemoteTrackPublication> from(
    _Person speaker, {
    required bool whispers,
  }) => [
    for (final person
        in app.room?.remoteParticipants.values ?? const <RemoteParticipant>[])
      if (person.identity.startsWith(speaker.id))
        for (final track in person.audioTrackPublications)
          if (Whisper.isName(track.name) == whispers) track,
  ];

  /// What came over the tracks in [publications].
  static Future<_Got> got(Iterable<RemoteTrackPublication> publications) async {
    var (packets, decoded, energy) = (0 as num, 0 as num, 0 as num);
    for (final publication in publications) {
      final reports = await publication.track?.receiver?.getStats() ?? [];
      for (final report in reports) {
        if (report.type != 'inbound-rtp') continue;
        packets += report.values['packetsReceived'] as num? ?? 0;
        energy += report.values['totalAudioEnergy'] as num? ?? 0;
      }
      decoded += decodedSoFar(reports);
    }
    return (packets: packets, decoded: decoded, energy: energy);
  }

  /// What comes over [publications] in some seconds.
  static Future<_Got> during(
    Iterable<RemoteTrackPublication> Function() publications, {
    int milliseconds = 2000,
  }) async {
    final before = await got(publications());
    await _wait(milliseconds);
    final after = await got(publications());
    return (
      packets: after.packets - before.packets,
      decoded: after.decoded - before.decoded,
      energy: after.energy - before.energy,
    );
  }
}

/// A changed app without sound, which keeps every key of the whispers that it hears.
class _KeyThief {
  _KeyThief._(this.server);

  final TestPerson server;

  /// By epoch.
  final keys = <int, Uint8List>{};
  late final WhisperAgreement whispers;

  static Future<_KeyThief> join(TestPerson person) async {
    final thief = _KeyThief._(person);
    final call = await person.joinKeysOnly();
    final me = (await person.access()).identity;
    final given = <HeardWhisper>{};
    thief.whispers = WhisperAgreement(
      me: me,
      host: _ThiefHost(
        person,
        await person.devices.forCall(me),
        () => call.serverKey,
        () {
          return {
            for (final one in call.members)
              one.identity: base64Encode(one.deviceKey),
          };
        },
      ),
      answers: WhisperAnswers(),
      onChanged: () {
        for (final whisper in thief.whispers.heard) {
          if (!given.add(whisper)) continue;
          whisper.giveKeysTo(
            MediaKeys(
              me: whisper.keyName,
              // The first in each slot is the key. Later it is overwritten.
              write: (_, slot, key) async =>
                  thief.keys[slot] ??= Uint8List.fromList(key),
              use: (_) async {},
              onFailed: () {},
            ),
          );
        }
      },
    );
    person.messages.listen(thief.whispers.receive);
    return thief;
  }
}

class _ThiefHost implements WhisperHost {
  _ThiefHost(this._server, this._device, this._serverKey, this._inCall);

  final TestPerson _server;
  final CallDevice _device;
  final List<int>? Function() _serverKey;
  final Map<String, String> Function() _inCall;

  @override
  String get channelId => _server.channelId;
  @override
  List<int>? get serverKey => _serverKey();
  @override
  String? keyInCall(String identity) => _inCall()[identity];
  @override
  DeviceTrust trustOf(String userId, String deviceKey) =>
      DeviceTrust.notVerified;
  @override
  bool accepts(String userId) => true;
  @override
  CallDevice newDevice() => _device.forCall();
  @override
  void send(Map<String, Object?> message) => _server.send(message);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;
  late List<TestPerson> others;

  setUp(() async {
    call = await TestCall.create();
    people = [];
    others = [];
  });
  tearDown(() async {
    await Future.wait([for (final person in people) person.app.leave()]);
    for (final person in [...people.map((one) => one.server), ...others]) {
      await person.disconnect();
    }
    for (final person in people) {
      expect(person.hasMixed, isFalse);
    }
  });

  Future<_Person> join({String? at}) async {
    final person = _Person(await call.person(at: at));
    people.add(person);
    await person.join();
    return person;
  }

  Future<List<_Person>> three() async {
    final all = [await join(), await join(), await join()];
    await _until(
      'three hear each other',
      () => all.every((one) => one.isInCallWith(2)),
    );
    return all;
  }

  testWidgets(
    'a whisper reaches only the chosen one, and the call hears nothing '
    'meanwhile (1)',
    (tester) async {
      final [a, b, c] = await three();
      await a.aimAt({b.id});
      await _until('it is ready', () => a.isReady);
      expect(a.whispers.sent.single.listeners.single.userId, b.id);
      expect(a.app.state.value.isMicrophoneOpen, isTrue);
      await _until('b has the keys', () => b.whispers.toMe.length == 1);
      expect(b.whispers.toMe.single.isKnown, isTrue);
      expect(b.whispers.toMe.single.code, a.whispers.sent.single.code);
      expect(c.whispers.toMe, isEmpty);
      // Nobody takes the whisper track for someone in the call, or for being muted.
      expect(c.app.state.value.people, hasLength(3));
      expect(c.app.state.value.people.any((one) => one.isMuted), isFalse);

      // A changed media server sends it to c too.
      await _until('c knows it', () => c.from(a, whispers: true).isNotEmpty);
      final stolen = c.from(a, whispers: true).single;
      expect(stolen.subscribed, isFalse);
      await stolen.subscribe();
      await _until('c gets it', () => stolen.track != null);

      await a.app.startWhisper('k');
      expect(a.whispers.isHeard, isTrue);
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      // What was said just before is still on its way.
      await _wait(1000);
      final [heard, normal, ofB] = await Future.wait([
        _Person.during(() => b.from(a, whispers: true)),
        _Person.during(() => c.from(a, whispers: false)),
        _Person.during(() => b.from(a, whispers: false)),
      ]);
      expect(heard.decoded, greaterThan(48000));
      expect(heard.energy, greaterThan(0));
      await _until(
        'b sees who whispers',
        () => b.whispers.toMe.single.isTalking,
      );
      for (final one in [a, b, c]) {
        final speaker = one.app.state.value.people.firstWhere(
          (person) => person.userId == a.id,
        );
        expect(speaker.isTalking, isFalse);
      }
      // Silence takes only a few packets.
      expect(normal.packets, greaterThan(2));
      expect(normal.energy, lessThan(1e-6));
      expect(ofB.energy, lessThan(1e-6));

      // Every key that c holds, on the track with the whisper.
      final receiver = stolen.track!.receiver!;
      for (final person in c.app.state.value.people) {
        await c.app.encryption!.keys!.place(receiver.receiverId, person.id);
        final got = await _Person.during(() => [stolen], milliseconds: 1000);
        expect(got.packets, greaterThan(20));
        expect(got.decoded, 0);
      }
      expect(c.app.encryption!.isWorkingOn(stolen), isFalse);

      await a.app.stopWhisper();
      expect(a.whispers.isHeard, isFalse);
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      await _until('it is open', () => a.app.state.value.isMicrophoneOpen);
      await _wait(500);
      final after = await _Person.during(() => c.from(a, whispers: false));
      expect(after.energy, greaterThan(0));
    },
  );

  testWidgets('someone who was removed can use no key from before (2)', (
    tester,
  ) async {
    final [a, b, c] = await three();
    final removed = await call.person();
    others.add(removed);
    final thief = await _KeyThief.join(removed);
    await a.aimAt({b.id, removed.id});
    await _until(
      'both listen',
      () => a.isReady && a.whispers.sent.single.listeners.length == 2,
    );
    await _until('they have a key', () => thief.keys.isNotEmpty);
    await _until('c knows it', () => c.from(a, whispers: true).isNotEmpty);
    final track = c.from(a, whispers: true).single;
    final speaker = track.participant.identity;

    /// Plays the track with a stolen key, on a changed app.
    Future<_Got> playWith(Map<int, Uint8List> keys) async {
      await track.unsubscribe();
      await _until('it is gone', () => track.track == null);
      final media = c.app.encryption!.receiveWith(
        track.name,
        sender: speaker,
        source: TrackSource.microphone,
      );
      for (final MapEntry(key: epoch, value: key) in keys.entries) {
        media.load(epoch, {track.name: Uint8List.fromList(key)});
      }
      await track.subscribe();
      await _until('it is back', () => track.track != null);
      return _Person.during(() => [track]);
    }

    await a.app.startWhisper('k');
    // This shows that the next part would notice a key that works.
    final before = await playWith(thief.keys);
    expect(before.decoded, greaterThan(20000));

    final old = {...thief.keys};
    await a.aimAt({b.id});
    // At once, and until the server has removed them.
    expect(a.whispers.isHeard, isFalse);
    expect(a.app.state.value.isMicrophoneOpen, isFalse);
    await _until('it goes on', () => a.whispers.isHeard);
    expect(a.whispers.sent.single.listeners.single.userId, b.id);
    await _wait(500);
    final after = await playWith(old);
    expect(after.packets, greaterThan(50));
    expect(after.decoded, 0);
    final ofB = await _Person.during(() => b.from(a, whispers: true));
    expect(ofB.decoded, greaterThan(48000));
  });

  testWidgets('someone who is removed and chosen again hears the whisper', (
    tester,
  ) async {
    final [a, b, c] = await three();
    Future<void> choose(Set<_Person> chosen) async {
      await a.aimAt({for (final one in chosen) one.id});
      await _until(
        '${chosen.length} listen',
        () =>
            a.isReady &&
            a.whispers.sent.single.listeners.length == chosen.length,
      );
      await _until(
        'only they have it',
        () => [b, c].every(
          (one) => one.whispers.toMe.length == (chosen.contains(one) ? 1 : 0),
        ),
      );
    }

    await choose({b, c});
    await a.app.startWhisper('k');
    for (var i = 0; i < 3; i++) {
      await _until('it is heard', () => a.whispers.isHeard);
      await _wait(1500);
      for (final one in [b, c]) {
        final got = await _Person.during(() => one.from(a, whispers: true));
        expect(got.decoded, greaterThan(48000));
        expect(
          one.app.encryption!.isWorkingOn(one.from(a, whispers: true).single),
          isTrue,
        );
      }
      await choose({c});
      // The media server sends them no more of it.
      await _wait(500);
      final nothing = await _Person.during(() => b.from(a, whispers: true));
      expect(nothing.packets, 0);
      await choose({b, c});
    }
  });

  testWidgets('the app lets in none of the server\'s own devices (3)', (
    tester,
  ) async {
    final [a, b, c] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);
    final sent = a.app.room!.localParticipant!.audioTrackPublications
        .firstWhere((one) => Whisper.isName(one.name));
    final group = sent.name.split(':').last;
    final identityOfB = a.whispers.sent.single.listeners.single.identity;
    void offer(String device) {
      final own = CallDevice(identity: device);
      a.server.pretend({
        'type': 'whisper_offer',
        'group_id': group,
        'device': device,
        'key_package': base64Encode(own.keyPackage()),
      });
    }

    final random = b.id.replaceRange(0, 8, '00000000');
    offer('${c.id}:$random');
    offer('${b.id}:$random');
    offer(identityOfB);
    await _wait(1000);
    final whisper = a.whispers.sent.single;
    expect(whisper.listeners.single.identity, identityOfB);
    expect(whisper.asking, isEmpty);
    expect(whisper.impostors.single.identity, identityOfB);
  });

  testWidgets('someone in another channel hears it once confirmed (3)', (
    tester,
  ) async {
    final attic = await call.anotherChannel();
    final a = await join();
    final d = await join(at: attic);
    final e = await join(at: attic);
    await _until(
      'both calls are up',
      () => d.isInCallWith(1) && e.isInCallWith(1) && a.isInCallWith(0),
    );
    await a.aimAt({d.id}, channel: attic);
    await a.app.startWhisper('k');
    await _until(
      'it asks',
      () => a.whispers.sent.single.asking.singleOrNull?.userId == d.id,
    );
    await _wait(1000);
    expect(a.whispers.sent.single.listeners, isEmpty);
    expect(a.whispers.isHeard, isFalse);
    expect(d.whispers.toMe, isEmpty);
    // Nobody there can see that they were chosen.
    expect(d.app.room!.remoteParticipants, hasLength(1));

    await a.app.answerWhisper(
      a.whispers.sent.single.asking.single,
      mayListen: true,
    );
    await _until('it goes on by itself', () => a.whispers.isHeard);
    await _until(
      'd hears it',
      () => d.whispers.toMe.any((one) => one.isTalking),
    );
    expect(d.whispers.toMe.single.isKnown, isFalse);
    expect(d.whispers.toMe.single.speaker, startsWith(a.id));
    // The extra connection is nobody in the call.
    for (final one in [d, e]) {
      expect(one.app.state.value.people, hasLength(2));
      expect(one.isInCallWith(1), isTrue);
    }
    final heard = await _Person.during(() => d.from(a, whispers: true));
    expect(heard.decoded, greaterThan(48000));

    // (4) It plays for nobody else, whatever the media server calls it.
    final track = _renamed(e.from(a, whispers: true).single, 'microphone');
    await track.subscribe();
    await _until('e gets it', () => track.track != null);
    final got = await _Person.during(() => [track]);
    expect(got.packets, greaterThan(50));
    expect(got.decoded, 0);
    expect(e.app.encryption!.isWorkingOn(track), isFalse);

    // Without a target there, nobody sees the connection any more.
    await a.app.stopWhisper();
    await a.app.setWhisperTargets([]);
    await _until(
      'it is gone',
      () => e.app.room!.remoteParticipants.length == 1,
    );
  });

  testWidgets('swapped labels let nobody hear one as the other (4)', (
    tester,
  ) async {
    final [a, b, _] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);
    await _until('b has it', () => b.from(a, whispers: true).isNotEmpty);
    var whisper = b.from(a, whispers: true).single;
    var normal = b.from(a, whispers: false).single;
    for (final one in [whisper, normal]) {
      await one.unsubscribe();
    }
    await _until(
      'both are gone',
      () => whisper.track == null && normal.track == null,
    );
    final names = (whisper: whisper.name, normal: normal.name);
    whisper = _renamed(whisper, names.normal);
    normal = _renamed(normal, names.whisper);
    for (final one in [whisper, normal]) {
      await one.subscribe();
    }
    await _until(
      'both are back',
      () => whisper.track != null && normal.track != null,
    );
    final ofNormal = await _Person.during(() => [normal]);
    await a.app.startWhisper('k');
    final ofWhisper = await _Person.during(() => [whisper]);
    for (final (one, got) in [(normal, ofNormal), (whisper, ofWhisper)]) {
      expect(got.packets, greaterThan(50));
      expect(got.decoded, 0);
      expect(b.app.encryption!.isWorkingOn(one), isFalse);
    }
    expect(b.whispers.toMe.single.isTalking, isFalse);
  });

  testWidgets('the call never hears a whisper, whatever happens to it (5)', (
    tester,
  ) async {
    final [a, b, c] = await three();
    final d = await call.person();
    others.add(d);
    await _KeyThief.join(d);
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);

    for (var i = 0; i < 40; i++) {
      await a.app.startWhisper('k');
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      await _wait(i % 7 * 15);
      await a.app.stopWhisper();
      expect(a.whispers.isHeard, isFalse);
      await _wait(i % 5 * 60);
      if (i == 20) await a.aimAt({b.id, d.id});
      if (i == 30) await a.aimAt({b.id});
    }
    await _until('it is ready again', () => a.isReady);

    // The person keeps talking all the time from here, with the key down.
    await a.app.startWhisper('k');
    await _wait(1000);
    final before = await _Person.got(c.from(a, whispers: false));
    Future<void> expectSilence() async {
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      final now = await _Person.got(c.from(a, whispers: false));
      expect(now.energy - before.energy, lessThan(1e-6));
    }

    await a.aimAt({b.id, d.id});
    await a.aimAt({b.id});
    await _wait(500);
    await expectSilence();

    await a.server.disconnect();
    expect(a.whispers.isHeard, isFalse);
    await _wait(500);
    await expectSilence();
    await a.server.connect();
    await _until('it goes on', () => a.whispers.isHeard);

    await a.app.useMicrophone((await a.app.microphones()).first);
    await _wait(500);
    await expectSilence();

    // The group ends, and another starts.
    final code = a.whispers.sent.single.code;
    a.server.pretend({
      'type': 'whisper_ended',
      'reason': 'over',
      'group_id': a.app.room!.localParticipant!.audioTrackPublications
          .firstWhere((one) => Whisper.isName(one.name))
          .name
          .split(':')
          .last,
    });
    expect(a.whispers.isHeard, isFalse);
    await _until(
      'it goes on',
      () => a.whispers.isHeard && a.whispers.sent.single.code != code,
    );
    await expectSilence();

    // The window loses the focus, so nobody knows about the key.
    await a.app.loseWhisperKey();
    expect(a.whispers.isLost, isTrue);
    expect(a.whispers.isHeard, isFalse);
    await _wait(1000);
    await expectSilence();
    await a.app.stopWhisper();
    await _until('it is open', () => a.app.state.value.isMicrophoneOpen);
  });

  testWidgets('the call never hears a whisper while it reconnects (5)', (
    tester,
  ) async {
    final [a, b, c] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);
    await a.app.startWhisper('k');
    await _wait(500);
    final phases = <CallPhase>{};
    a.app.state.addListener(() {
      phases.add(a.app.state.value.phase);
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
    });
    // Everything is sent again on a new connection.
    await a.app.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'it reconnects',
      () => phases.contains(CallPhase.reconnecting),
    );
    await _until('it goes on', () => a.whispers.isHeard, seconds: 40);
    await _until(
      'b hears it',
      () => b.whispers.toMe.any((one) => one.isTalking),
    );
    final got = await _Person.during(() => c.from(a, whispers: false));
    expect(got.energy, lessThan(1e-6));
  });

  testWidgets('someone muted by a moderator can not whisper (6)', (
    tester,
  ) async {
    final [a, b, _] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);
    await a.app.setMuted(true);
    await a.app.startWhisper('k');
    expect(a.whispers.isHeard, isTrue);
    await call.moderate('PUT', a.id, 'mute');
    await _until('it stops', () => !a.whispers.isHeard);
    await _until(
      'nothing is sent',
      () => a.app.room!.localParticipant!.audioTrackPublications.isEmpty,
    );
  });

  testWidgets('nobody hears a whisper while a check has the microphone', (
    tester,
  ) async {
    final [a, b, _] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady);
    await a.app.startWhisper('k');
    expect(a.whispers.isHeard, isTrue);
    final before = await _Person.during(() => b.from(a, whispers: true));
    expect(before.energy, greaterThan(0));
    final pause = a.app.check.pause(onUnmute: () {})!;
    expect(a.whispers.isHeard, isFalse);
    // What was said just before is still on its way.
    await _wait(1000);
    final got = await _Person.during(() => b.from(a, whispers: true));
    expect(got.energy, lessThan(1e-6));
    await a.app.stopWhisper();
    await a.app.startWhisper('k');
    expect(a.whispers.isHeard, isFalse);
    await pause.end(opensAgain: true);
    await _until('it goes on', () => a.whispers.isHeard);
  });

  /// Two of them step aside, and hear each other.
  Future<void> stepAside(_Person a, _Person b) async {
    await Future.wait([
      a.app.stepAside({b.id}),
      b.app.stepAside({a.id}),
    ]);
    for (final one in [a, b]) {
      // At once, also before anyone hears them there.
      expect(one.app.state.value.isMicrophoneOpen, isFalse);
    }
    await _until('they hear each other', () => a.isAside && b.isAside);
  }

  testWidgets('those who stepped aside hear each other, and the call hears '
      'nothing of them (1)', (tester) async {
    final [a, b, c] = await three();
    expect(a.app.state.value.isMicrophoneOpen, isTrue);
    await stepAside(a, b);
    expect(a.app.state.value.aside!.hearing, {b.id});
    // It is nobody's whisper on the screens.
    expect(a.whispers.sent, isEmpty);
    expect(b.whispers.toMe, isEmpty);
    expect(c.whispers.toMe, isEmpty);

    // A changed media server sends it to c too.
    await _until('c knows it', () => c.from(a, whispers: true).isNotEmpty);
    final stolen = c.from(a, whispers: true).single;
    expect(stolen.subscribed, isFalse);
    await stolen.subscribe();
    await _until('c gets it', () => stolen.track != null);
    // What was said just before is still on its way.
    await _wait(1000);
    final [ofA, ofB, normalOfA, normalOfB] = await Future.wait([
      _Person.during(() => b.from(a, whispers: true)),
      _Person.during(() => a.from(b, whispers: true)),
      _Person.during(() => c.from(a, whispers: false)),
      _Person.during(() => c.from(b, whispers: false)),
    ]);
    for (final heard in [ofA, ofB]) {
      expect(heard.decoded, greaterThan(48000));
      expect(heard.energy, greaterThan(0));
    }
    for (final normal in [normalOfA, normalOfB]) {
      expect(normal.packets, greaterThan(2));
      expect(normal.energy, lessThan(1e-6));
    }
    await _until(
      'b sees who talks',
      () => b.app.state.value.aside!.talking.contains(a.id),
    );
    final seen = c.app.state.value.people.firstWhere(
      (person) => person.userId == a.id,
    );
    expect((seen.isTalking, seen.isMuted), (false, false));

    // Every key that c holds, on the track with the whisper.
    final receiver = stolen.track!.receiver!;
    for (final person in c.app.state.value.people) {
      await c.app.encryption!.keys!.place(receiver.receiverId, person.id);
      final got = await _Person.during(() => [stolen], milliseconds: 1000);
      expect(got.packets, greaterThan(20));
      expect(got.decoded, 0);
    }

    // One goes back themselves, which leaves the other one alone.
    await a.app.comeBack(wentBack: true);
    await b.app.comeBack(wentBack: false);
    expect(a.app.state.value.isMicrophoneOpen, isFalse);
    await _until('it is open', () => a.app.state.value.isMicrophoneOpen);
    await _wait(1000);
    expect(b.app.state.value.isMuted, isTrue);
    final [again, nothing] = await Future.wait([
      _Person.during(() => c.from(a, whispers: false)),
      _Person.during(() => c.from(b, whispers: false)),
    ]);
    expect(again.energy, greaterThan(0));
    expect(nothing.energy, lessThan(1e-6));
  });

  testWidgets('the call never hears those who stepped aside, whatever '
      'happens to them (5)', (tester) async {
    final [a, b, c] = await three();
    final d = await call.person();
    others.add(d);
    await _KeyThief.join(d);
    // Back and forth quickly. What a says before and after is for the call.
    for (var i = 0; i < 20; i++) {
      await a.app.stepAside({if (i.isEven) b.id else d.id});
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      await _wait(i % 7 * 15);
      await a.app.comeBack(wentBack: true);
      expect(a.app.state.value.aside, isNull);
      await _wait(i % 5 * 60);
    }

    await stepAside(a, b);
    await _wait(1000);
    // The person keeps talking all the time from here.
    final phases = <CallPhase>{};
    a.app.state.addListener(() {
      final state = a.app.state.value;
      phases.add(state.phase);
      if (state.aside != null) expect(state.isMicrophoneOpen, isFalse);
    });
    var before = await _Person.got(c.from(a, whispers: false));
    Future<void> expectSilence() async {
      expect(a.app.state.value.isMicrophoneOpen, isFalse);
      final now = await _Person.got(c.from(a, whispers: false));
      expect(now.energy - before.energy, lessThan(1e-6));
    }

    // Someone comes and goes.
    for (var i = 0; i < 5; i++) {
      await a.app.stepAside({b.id, d.id});
      await _wait(i * 100);
      await a.app.stepAside({b.id});
      await _wait(i * 50);
    }
    await _until('they hear each other again', () => a.isAside);
    await expectSilence();

    await a.app.setMuted(true);
    expect(a.isAside, isFalse);
    await a.app.setMuted(false);
    await _until('b hears a again', () => a.isAside);
    await expectSilence();

    await a.server.disconnect();
    await _wait(500);
    await expectSilence();
    await a.server.connect();
    await _until('it goes on', () => a.isAside);

    await a.app.useMicrophone((await a.app.microphones()).first);
    await _wait(500);
    await expectSilence();

    // Everything is sent again on a new connection.
    await a.app.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'it reconnects',
      () => phases.contains(CallPhase.reconnecting),
    );
    await _until('b hears a again', () => a.isAside, seconds: 40);
    // The new track counts from zero.
    before = (packets: 0, decoded: 0, energy: 0);
    await _wait(2000);
    await expectSilence();
    final ofB = await _Person.during(() => b.from(a, whispers: true));
    expect(ofB.decoded, greaterThan(48000));

    // It ends without a having said so.
    await a.app.comeBack(wentBack: false);
    await _wait(1000);
    expect(a.app.state.value.isMuted, isTrue);
    await expectSilence();
  });

  testWidgets('someone muted by a moderator is not heard aside either (6)', (
    tester,
  ) async {
    final [a, b, _] = await three();
    await stepAside(a, b);
    await call.moderate('PUT', a.id, 'mute');
    await _until('it stops', () => !a.isAside);
    await _until(
      'nothing is sent',
      () => a.app.room!.localParticipant!.audioTrackPublications.isEmpty,
    );
  });

  final measure = Platform.environment['NULL9_MEASURE_WHISPERS'] != null;

  testWidgets('measures the delay of the first sound (9)', (tester) async {
    final [a, b, _] = await three();
    await a.aimAt({b.id});
    await _until('it is ready', () => a.isReady && b.whispers.toMe.isNotEmpty);
    await a.app.setNoiseSuppression(NoiseSuppression.off);
    await _wait(3000);
    await _until('it is ready again', () => a.isReady);
    final levels = <String, DateTime?>{};
    final stops = <Future<void> Function()>[];
    for (final whispers in [true, false]) {
      final track = b.from(a, whispers: whispers).single.track!;
      stops.add(
        (track as RemoteAudioTrack).addAudioRenderer(
          onFrame: (piece) {
            // Louder than what is left of a sound that has ended.
            if (loudness(piece.data) > 0.01) {
              levels['$whispers'] ??= DateTime.now();
            }
          },
        ),
      );
    }
    Future<int> time(
      bool whispers,
      Future<void> Function() press,
      Future<void> Function() release,
    ) async {
      levels.clear();
      final start = DateTime.now();
      await press();
      await _until('it is heard', () => levels['$whispers'] != null);
      final took = levels['$whispers']!.difference(start).inMilliseconds;
      await release();
      await _wait(900);
      return took;
    }

    await a.app.setMicrophoneOpen(false);
    await _wait(1000);
    final normal = <int>[];
    final whisper = <int>[];
    for (var i = 0; i < 25; i++) {
      normal.add(
        await time(
          false,
          () => a.app.setMicrophoneOpen(true),
          () => a.app.setMicrophoneOpen(false),
        ),
      );
      whisper.add(
        await time(true, () => a.app.startWhisper('k'), a.app.stopWhisper),
      );
    }
    for (final stop in stops) {
      await stop();
    }
    normal.sort();
    whisper.sort();
    // ignore: avoid_print
    print('First sound in ms. Normal: $normal. Whisper: $whisper.');
    expect(whisper[12] - normal[12], lessThanOrEqualTo(50));
  }, skip: !measure);

  testWidgets('measures how late the microphone hands over sound', (
    tester,
  ) async {
    final a = await join();
    await _until('it is up', () => a.isInCallWith(0));
    await a.app.setNoiseSuppression(NoiseSuppression.off);
    await _wait(3000);
    var isQuiet = false;
    final levels = a.app.microphoneLevel.listen(
      (level) => isQuiet = level < 0.01,
    );
    final late = <int>[];
    for (var i = 0; i < 15; i++) {
      await _until('it hears something', () => !isQuiet);
      await Process.run('pactl', ['set-source-mute', '@DEFAULT_SOURCE@', '1']);
      final clock = Stopwatch()..start();
      while (!isQuiet && clock.elapsedMilliseconds < 2000) {
        await _wait(1);
      }
      late.add(clock.elapsedMilliseconds);
      await Process.run('pactl', ['set-source-mute', '@DEFAULT_SOURCE@', '0']);
      await _wait(300);
    }
    await levels.cancel();
    // ignore: avoid_print
    print('Sound kept coming for, in ms: ${late..sort()}');
    expect(late.last, lessThan(150));
  }, skip: !measure);

  testWidgets('measures what each extra connection costs', (tester) async {
    final a = await join();
    final there = <String>[];
    for (var i = 0; i < 4; i++) {
      final channel = await call.anotherChannel();
      there.add(channel);
      others.add(await call.person(at: channel));
      await _KeyThief.join(others.last);
    }
    for (final i in [0, 1, 2, 3, 4, 4]) {
      final isHeld = a.whispers.sent.length == 4;
      if (isHeld) await a.app.startWhisper('k');
      await a.app.setWhisperTargets([
        for (final channel in there.take(i))
          WhisperTarget(keyId: 'k', channelId: channel),
      ]);
      await _until('they are ready', () {
        for (final one in a.whispers.sent.expand((one) => one.asking)) {
          unawaited(a.app.answerWhisper(one, mayListen: true));
        }
        return a.whispers.sent.length == i &&
            a.whispers.sent.every((one) => one.isReady);
      }, seconds: 40);
      await _wait(3000);
      final (cpu, sent) = (_cpuTicks(), _sentBytes());
      await _wait(10000);
      final memory = File('/proc/self/status')
          .readAsLinesSync()
          .firstWhere((line) => line.startsWith('VmRSS'));
      // ignore: avoid_print
      print(
        '$i extra${isHeld ? ', whispering' : ''}: CPU ${(_cpuTicks() - cpu) / 10}% of a core, '
        '${(_sentBytes() - sent) * 8 / 10000} kbit/s on this machine, $memory',
      );
    }
  }, skip: !measure);
}

/// Hundredths of a second that this program has used.
int _cpuTicks() {
  final fields = File('/proc/self/stat')
      .readAsStringSync()
      .split(') ')
      .last
      .split(' ');
  return int.parse(fields[11]) + int.parse(fields[12]);
}

/// What the whole machine sent to itself.
int _sentBytes() => int.parse(
  File('/proc/net/dev')
      .readAsLinesSync()
      .firstWhere((line) => line.trim().startsWith('lo:'))
      .trim()
      .split(RegExp(r'\s+'))[9],
);
