// Runs real calls through a real media server. See ../README.md.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RoomDebugMethods;
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';

final _server = Platform.environment['NULL9_TEST_SERVER'] ?? '';
final _tokens = [
  Platform.environment['NULL9_TEST_TOKEN_A'] ?? '',
  Platform.environment['NULL9_TEST_TOKEN_B'] ?? '',
];

CallAccess _access(int person, {String key = 'integration test key'}) =>
    CallAccess.parse(server: _server, token: _tokens[person], testKey: key);

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

extension on LiveKitCallService {
  CallPerson? get other =>
      state.value.people.where((person) => !person.isMe).firstOrNull;
  CallPerson? get me =>
      state.value.people.where((person) => person.isMe).firstOrNull;
}

/// How much of our own voice was sent, a few times a second for [time]: the packets, and
/// the bytes in them, since the last look.
Future<List<({int packets, int bytes})>> _voiceSent(
  LiveKitCallService person,
  Duration time,
) async {
  final sender = person
      .room!
      .localParticipant!
      .audioTrackPublications
      .single
      .track!
      .transceiver!
      .sender;
  final sent = <({int packets, int bytes})>[];
  ({int packets, int bytes})? last;
  final clock = Stopwatch()..start();
  while (clock.elapsed < time) {
    final voice = (await sender.getStats())
        .firstWhere((report) => report.type == 'outbound-rtp')
        .values;
    final now = (
      packets: (voice['packetsSent'] as num).toInt(),
      bytes: (voice['bytesSent'] as num).toInt(),
    );
    if (last != null && now.packets > last.packets) {
      sent.add((
        packets: now.packets - last.packets,
        bytes: now.bytes - last.bytes,
      ));
    }
    last = now;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return sent;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late LiveKitCallService a;
  late LiveKitCallService b;
  setUp(() {
    a = LiveKitCallService();
    b = LiveKitCallService();
  });
  tearDown(() async {
    await a.leave();
    await b.leave();
  });

  Future<void> bothJoin() async {
    await a.join(_access(0));
    await b.join(_access(1));
    await _until(
      'both hear each other encrypted',
      () =>
          (a.other?.isEncrypted ?? false) &&
          (b.other?.isEncrypted ?? false) &&
          a.me!.isEncrypted &&
          b.me!.isEncrypted,
    );
  }

  testWidgets('two people hear each other, encrypted', (tester) async {
    await bothJoin();
    expect(a.state.value.phase, CallPhase.inCall);
  });

  testWidgets('others see someone mute, unmute and leave', (tester) async {
    await bothJoin();
    await a.setMuted(true);
    await _until('b sees a muted', () => b.other!.isMuted);
    // Long enough for the server to send its own silence in a's place.
    await Future<void>.delayed(const Duration(seconds: 2));
    await a.setMuted(false);
    await _until(
      'b hears a again',
      () => !b.other!.isMuted && b.other!.isEncrypted,
    );
    await a.leave();
    expect(a.state.value.phase, CallPhase.idle);
    await _until('b sees a gone', () => b.other == null);
  });

  testWidgets('packet sizes say nothing about the voice', (tester) async {
    Future<void> expectOneSize() async {
      // The size settles once the connection knows how much it can carry.
      await Future<void>.delayed(const Duration(seconds: 5));
      final sent = await _voiceSent(a, const Duration(seconds: 5));
      final packets = sent.fold(0, (sum, now) => sum + now.packets);
      expect(packets, greaterThan(200), reason: 'The microphone hears nothing');
      expect({for (final now in sent) now.bytes / now.packets}, hasLength(1));
    }

    await bothJoin();
    await expectOneSize();
    await a.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'a is reconnecting',
      () => a.state.value.phase == CallPhase.reconnecting,
    );
    await _until('a is back', () => a.me?.isEncrypted ?? false);
    await expectOneSize();
  });

  testWidgets('almost nothing is sent while muted', (tester) async {
    await bothJoin();
    await a.setMuted(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    final sent = await _voiceSent(a, const Duration(seconds: 4));
    // Talking takes 200 packets. Quiet still takes a few, all alike.
    expect(sent.fold(0, (sum, now) => sum + now.packets), lessThan(40));
  });

  testWidgets('someone with another test key is never played', (tester) async {
    await a.join(_access(0));
    await b.join(_access(1, key: 'some other test key'));
    await _until('they see each other', () => a.other != null);
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(a.other!.isEncrypted, isFalse);
    expect(b.other!.isEncrypted, isFalse);
  });

  testWidgets('a rebuilt connection is checked again', (tester) async {
    await bothJoin();
    await a.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'a is reconnecting',
      () => a.state.value.phase == CallPhase.reconnecting,
    );
    expect(a.me!.isEncrypted, isFalse);
    await _until(
      'both hear each other again',
      () =>
          a.state.value.phase == CallPhase.inCall &&
          a.me!.isEncrypted &&
          (a.other?.isEncrypted ?? false) &&
          (b.other?.isEncrypted ?? false),
    );
  });

  testWidgets('a refused token says so and leaves nothing behind', (
    tester,
  ) async {
    await expectLater(
      a.join(
        CallAccess.parse(
          server: _server,
          token: 'not-a-token',
          testKey: 'integration test key',
        ),
      ),
      throwsA(isA<CallException>()),
    );
    expect(a.state.value.phase, CallPhase.idle);
    await a.join(_access(0));
    expect(a.state.value.phase, CallPhase.inCall);
  });

  testWidgets('lists and picks microphones and speakers', (tester) async {
    await bothJoin();
    final microphones = await a.microphones();
    final speakers = await a.speakers();
    expect(microphones, isNotEmpty);
    expect(speakers, isNotEmpty);
    await a.useMicrophone(microphones.last);
    await a.useSpeaker(speakers.last);
  });

  testWidgets('the other person sees a shared screen until it stops', (
    tester,
  ) async {
    await bothJoin();
    final sources = await a.shareSources();
    await a.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
    );
    await _until(
      'b gets the encrypted share',
      () => b.state.value.shares.any((share) => share.isEncrypted),
    );
    await a.stopShare();
    await _until('the share is gone', () => b.state.value.shares.isEmpty);
    expect(a.state.value.shares, isEmpty);
  });
}
