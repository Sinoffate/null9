// Whole calls: a real Null9 server, a real media server and real sound. The README says
// how to run it.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show Room, RemoteTrack;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/comings_and_goings.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/state/code_checks.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'plain_connection.dart';
import 'silent_player.dart';
import 'test_server.dart';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Whether [who] is in a private call with [others] other people, and hears them all.
bool _hears(LiveKitCallService who, int others) {
  final state = who.state.value;
  return state.phase == CallPhase.inCall &&
      state.isPrivate &&
      state.people.length == others + 1 &&
      state.people.every((person) => person.isEncrypted);
}

/// Cuts the network, or puts it back. See the README.
final _cut = Platform.environment['NULL9_TEST_CUT'];

Future<void> _setCut(String to) async {
  final [program, ...first] = _cut!.split(' ');
  final done = await Process.run(program, [
    ...first,
    to,
    testServer.split(':').last,
  ]);
  if (done.exitCode != 0) fail('Could not turn the cut $to: ${done.stderr}');
}

/// How many packets of sound have come from the other person.
Future<num> _packets(LiveKitCallService who) async {
  final track = who
      .room
      ?.remoteParticipants
      .values
      .firstOrNull
      ?.audioTrackPublications
      .firstOrNull
      ?.track;
  try {
    final reports = await (track as RemoteTrack?)?.receiver?.getStats() ?? [];
    return reports
                .where((report) => report.type == 'inbound-rtp')
                .firstOrNull
                ?.values['packetsReceived']
            as num? ??
        0;
  } catch (_) {
    return 0; // The connection is being rebuilt.
  }
}

/// Watches two people for 15 seconds, and returns how long it took until both were in
/// a private call and heard each other without another break.
Future<Duration> _backForGood(List<LiveKitCallService> services) async {
  final clock = Stopwatch()..start();
  final before = [for (final _ in services) 0 as num];
  final heardAt = [for (final _ in services) Duration.zero];
  final startedAt = [for (final _ in services) Duration.zero];
  while (clock.elapsed < const Duration(seconds: 15)) {
    for (final (i, who) in services.indexed) {
      final packets = await _packets(who);
      final now = clock.elapsed;
      // In a pause between words there are packets too, but fewer.
      final isBreak = now - heardAt[i] > const Duration(seconds: 1);
      if (!_hears(who, 1)) {
        startedAt[i] = now;
      } else if (packets != before[i]) {
        if (isBreak) startedAt[i] = now;
        heardAt[i] = now;
      } else if (isBreak) {
        startedAt[i] = now;
      }
      before[i] = packets;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return startedAt.reduce((a, b) => a > b ? a : b);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<LiveKitCallService> services;
  late List<TestPerson> people;

  setUp(() async {
    call = await TestCall.create();
    services = [];
    people = [];
  });
  tearDown(() async {
    for (final service in services) {
      await service.leave();
    }
    for (final person in people) {
      await person.disconnect();
    }
  });

  Future<LiveKitCallService> join() async {
    final person = await call.person();
    final service = LiveKitCallService();
    people.add(person);
    services.add(service);
    await service.join(await person.access());
    return service;
  }

  /// Someone in the call through everything that the app itself uses.
  Future<Session> joinWithApp() async {
    final person = await call.person();
    // Only the app's own connection may speak for them.
    await person.disconnect();
    final service = LiveKitCallService();
    services.add(service);
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = person.token;
    final session = Session(
      knownDevices: KnownDevices(null),
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () => connectLive(address, person.token),
      // Open whatever is heard, so that the sound never stops.
      voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
      onEnded: (end) => fail('$end'),
    );
    addTearDown(session.dispose);
    session.start();
    await _until(
      'the app is connected',
      () => session.liveStatus.value.isConnected && session.server != null,
    );
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == call.channel),
    );
    expect(session.callNotice, isNull);
    return session;
  }

  testWidgets('the app itself joins and leaves a private call', (tester) async {
    final a = await joinWithApp();
    final b = await joinWithApp();
    await _until(
      'they hear each other',
      () => _hears(services[0], 1) && _hears(services[1], 1),
    );
    expect(services[0].state.value.code, services[1].state.value.code);
    await b.leaveCall();
    await _until('one is left', () => _hears(services[0], 0));
    expect(a.callChannel, isNotNull);
  });

  testWidgets('the app follows a moderator, and never unmutes by itself', (
    tester,
  ) async {
    final a = await joinWithApp();
    final b = await joinWithApp();
    final [ofA, ofB] = services;
    final attic = await call.anotherChannel();
    final id = b.account.id;
    await _until(
      'they hear each other',
      () => _hears(ofA, 1) && _hears(ofB, 1),
    );

    // Two people in one app share its sound devices, and now and then a reopened
    // microphone then stays silent. So from here on only b has one, and after a move
    // this checks what b sends, not what it sounds like.
    for (final channel in [call.channel, attic]) {
      await call.moderate('PUT', a.account.id, 'mute', from: channel);
    }
    await _until('a only listens', () => !ofA.state.value.maySpeak);
    bool isHeard() =>
        ofA.state.value.isPrivate &&
        ofA.state.value.people.length == 2 &&
        ofB.state.value.people.length == 2 &&
        [ofA, ofB].every(
          (one) => one.state.value.people.any(
            (person) => person.userId == id && person.isEncrypted,
          ),
        );
    bool isSending() =>
        ofA.state.value.isPrivate &&
        ofB.room!.localParticipant!.audioTrackPublications.length == 1 &&
        ofA.state.value.people.any(
          (person) => person.userId == id && !person.isMuted,
        );
    await _until('b is heard', isHeard);

    await call.moderate('PUT', id, 'mute');
    await _until('b may not speak', () => !ofB.state.value.maySpeak);
    await _until(
      'a sees b muted',
      () => ofA.state.value.people.every((one) => one.isMuted),
    );
    expect(ofB.state.value.isMuted, isTrue);
    await _until(
      'b sends nothing',
      () => ofB.room!.localParticipant!.audioTrackPublications.isEmpty,
    );
    await _until('b is told', () => b.callNotice!.contains('muted you'));

    await call.moderate('DELETE', id, 'mute');
    await _until('b may speak', () => ofB.state.value.maySpeak);
    await _until('b is told', () => b.callNotice!.contains('ended your mute'));
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(ofB.state.value.isMuted, isTrue);
    expect(ofB.room!.localParticipant!.audioTrackPublications, isEmpty);
    await ofB.setMuted(false);
    await _until('b is heard again', isHeard);

    await call.moderate('POST', id, 'move', body: {'channel_id': attic});
    await _until(
      'b is in the other call',
      () =>
          b.callChannel?.id == attic &&
          ofB.state.value.phase == CallPhase.inCall &&
          ofB.state.value.isPrivate,
    );
    await _until('a is alone', () => ofA.state.value.people.length == 1);
    expect(ofB.state.value.isMuted, isTrue);
    await a.joinCall(
      a.server!.channels.firstWhere((channel) => channel.id == attic),
    );
    expect(isSending(), isFalse);
    await ofB.setMuted(false);
    await _until('b is sending there', isSending);
    expect(ofA.state.value.code, ofB.state.value.code);

    await call.moderate('PUT', id, 'removal', from: attic);
    await _until('b is out', () => ofB.state.value.phase == CallPhase.idle);
    await _until('b is told', () => b.callNotice!.contains('took you out'));
    final there = b.server!.channels.firstWhere((one) => one.id == attic);
    await b.joinCall(there);
    expect(b.callChannel, isNull);
    expect(b.callNotice, isNotNull);
    await call.moderate('DELETE', id, 'removal', from: attic);
    await b.joinCall(there);
    await _until('b is sending again', isSending);
  });

  testWidgets('the app tells who came back from who is new', (tester) async {
    final a = await joinWithApp();
    final b = await joinWithApp();
    final checks = a.codeChecks;
    await _until('they share keys', () => checks.others.length == 1);
    expect(checks.news, endsWith(' joined'));
    checks.mark(checks.others.single, seen: checks.code!, matches: true);
    expect(checks.comparedCount, 1);
    final channel = b.callChannel!;

    await b.leaveCall();
    await _until('b is out', () => checks.others.isEmpty);
    await b.joinCall(channel);
    await _until('b is back', () => checks.others.length == 1);
    expect(checks.warnings, isEmpty);
    expect(checks.news, endsWith(' is back'));
    expect(checks.comparedCount, 0);
    expect(b.codeChecks.code, checks.code);

    checks.mark(checks.others.single, seen: checks.code!, matches: true);
    await joinWithApp();
    await _until('a third is in', () => checks.others.length == 2);
    // Whoever came back a moment ago can still be named after them.
    expect(checks.news, contains(' joined'));
    expect(checks.comparedCount, 0);
  });

  testWidgets('the app plays a sound when someone leaves and comes back', (
    tester,
  ) async {
    final a = await joinWithApp();
    final player = SilentPlayer();
    final sounds = CallSounds(voice: a.voice, player: player);
    addTearDown(sounds.dispose);
    Future<void> hear(Tone tone) async {
      await _until('$tone plays', () => player.played.isNotEmpty);
      // Nothing else may follow, such as when their keys come or go.
      await Future<void>.delayed(
        ComingsAndGoings.pause + const Duration(milliseconds: 500),
      );
      expect(player.played, [tone]);
      player.played.clear();
    }

    final b = await joinWithApp();
    await hear(Tone.arrive);
    final channel = b.callChannel!;
    for (var i = 0; i < 2; i++) {
      await b.leaveCall();
      await hear(Tone.depart);
      await b.joinCall(channel);
      await hear(Tone.arrive);
    }
  });

  testWidgets('two people verify each other, and nobody else', (tester) async {
    final a = await joinWithApp();
    final b = await joinWithApp();
    final (ofA, ofB) = (a.codeChecks, b.codeChecks);
    bool isVerified(CodeChecks one) =>
        one.others.every((other) => one.trustOf(other) == DeviceTrust.verified);
    PersonCheck? check(CodeChecks one) => one.checkOf(one.others.single);
    await _until(
      'they share a code of their own',
      () =>
          ofA.others.length == 1 &&
          ofB.others.length == 1 &&
          check(ofA)?.code == check(ofB)?.code &&
          check(ofA) != null,
    );
    expect(check(ofA)!.code, isNot(ofA.code));
    final old = check(ofA)!;
    expect(await ofA.confirm(old), isTrue);
    expect(isVerified(ofA), isTrue);
    // Each app remembers only what its own person did.
    expect(isVerified(ofB), isFalse);

    final channel = b.callChannel!;
    await b.leaveCall();
    await _until('b is out', () => ofA.others.isEmpty);
    await b.joinCall(channel);
    await _until('b is back', () => ofA.others.length == 1);
    expect(isVerified(ofA), isTrue);
    expect(check(ofA)!.code, isNot(old.code));
    expect(await ofA.confirm(old), isFalse);

    await joinWithApp();
    await _until('a third is in', () => ofA.others.length == 2);
    expect(isVerified(ofA), isFalse);
    expect(ofA.others.map(ofA.trustOf).toSet(), {
      DeviceTrust.verified,
      DeviceTrust.notVerified,
    });
  });

  testWidgets('three people hear each other and see one code', (tester) async {
    final a = await join();
    final b = await join();
    await _until('two hear each other', () => _hears(a, 1) && _hears(b, 1));
    final before = a.state.value.code;
    expect(before, matches(RegExp(r'^\d{5}( \d{5}){5}$')));
    expect(b.state.value.code, before);

    final c = await join();
    await _until(
      'three hear each other',
      () => [a, b, c].every((one) => _hears(one, 2)),
    );
    expect(a.state.value.code, isNot(before));
    expect({for (final one in services) one.state.value.code}, hasLength(1));

    await c.leave();
    await _until('two are left', () => _hears(a, 1) && _hears(b, 1));
  });

  testWidgets('sound goes on while the Null9 server is away', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    final phases = <CallPhase>{};
    b.state.addListener(() => phases.add(b.state.value.phase));
    await people[1].disconnect();
    await Future<void>.delayed(const Duration(seconds: 5));
    await people[1].connect();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(phases.difference({CallPhase.inCall}), isEmpty);
    expect(_hears(a, 1) && _hears(b, 1), isTrue);
  });

  testWidgets('comes back by itself with new keys', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    final before = a.state.value.code;

    people[1].pretend({'type': 'call_rejoin', 'reason': 'out_of_step'});
    // At once, not a moment later.
    expect(b.state.value.phase, CallPhase.reconnecting);
    expect(b.state.value.isPrivate, isFalse);
    expect(b.state.value.code, isNull);
    expect(b.state.value.people.any((one) => one.isEncrypted), isFalse);
    await _until(
      'they hear each other again',
      () => _hears(a, 1) && _hears(b, 1) && a.state.value.code != before,
    );
    expect(b.state.value.code, a.state.value.code);
  });

  testWidgets('someone who only has the keys is in the list', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    await b.room!.disconnect();
    // Leaving the media server also ends their call, so join the keys by hand.
    await _until('b is gone', () => a.state.value.people.length == 1);
    final hidden = await call.person();
    people.add(hidden);
    final keys = await hidden.joinKeysOnly();
    await _until('a sees them', () => a.state.value.people.length == 2);
    final other = a.state.value.people.last;
    expect(other.isConnected, isFalse);
    expect(other.id, startsWith(hidden.id));
    keys.leave();
  });

  testWidgets('someone who leaves and comes back has the same device key', (
    tester,
  ) async {
    final watcher = await call.person();
    people.add(watcher);
    final seen = await watcher.joinKeysOnly();
    final person = await call.person();
    people.add(person);
    final service = LiveKitCallService();
    services.add(service);
    List<int>? key() => seen.members
        .where((member) => member.identity.startsWith(person.id))
        .firstOrNull
        ?.deviceKey;

    await service.join(await person.access());
    await _until('they are in', () => key() != null);
    final before = key();
    await service.leave();
    await _until('they are out', () => key() == null);
    await service.join(await person.access());
    await _until('they are back', () => key() != null);
    expect(key(), before);
    seen.leave();
  });

  for (final (seconds, limit) in [(10, 3), (30, 10)]) {
    testWidgets(
      'comes back by itself after $seconds seconds without a network',
      (tester) async {
        await joinWithApp();
        await joinWithApp();
        await _until(
          'they hear each other',
          () => services.every((one) => _hears(one, 1)),
        );
        await _setCut('on');
        try {
          await Future<void>.delayed(Duration(seconds: seconds));
        } finally {
          await _setCut('off');
        }
        final took = await _backForGood(services);
        // ignore: avoid_print
        print('Back ${took.inMilliseconds} ms after a cut of $seconds s');
        expect(took, lessThan(Duration(seconds: limit)));
      },
      skip: _cut == null,
    );
  }

  testWidgets('joining from somewhere else ends the first, and says why', (
    tester,
  ) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    final access = await people[1].access();
    final copy = Room();
    addTearDown(copy.dispose);
    await copy.connect(
      access.server,
      access.token,
      connectOptions: plainConnection,
    );
    await _until('b is out', () => b.state.value.phase == CallPhase.idle);
    expect(b.state.value.notice, contains('somewhere else'));
  });

  testWidgets('someone who is removed is out, and says why', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    await call.remove(people[1]);
    await _until('b is out', () => b.state.value.phase == CallPhase.idle);
    expect(b.state.value.notice, contains('removed'));
    await _until('a is alone', () => _hears(a, 0));
  });
}
