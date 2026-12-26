// Runs real calls through a real media server. See ../README.md.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show RoomDebugMethods, Track;
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/share_support.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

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
  GatedMicrophone? get microphone =>
      room?.localParticipant?.audioTrackPublications.firstOrNull?.track
          as GatedMicrophone?;
  bool get builtInNoiseRemoval => microphone!.hasBuiltInNoiseRemoval;
  CallPerson? get other =>
      state.value.people.where((person) => !person.isMe).firstOrNull;
  CallPerson? get me =>
      state.value.people.where((person) => person.isMe).firstOrNull;
}

/// Opens the real microphone, but only when the test says so.
class _SlowMicrophone {
  final isAsked = Completer<void>();
  final mayOpen = Completer<void>();
  GatedMicrophone? microphone;

  Future<GatedMicrophone> open(
    bool Function() isAllowed, {
    bool builtInNoiseRemoval = true,
  }) async {
    isAsked.complete();
    await mayOpen.future;
    return microphone = await GatedMicrophone.open(isAllowed);
  }
}

/// Says whatever the test wants about how the cleaning goes.
class _FakeCleaner implements VoiceCleaner {
  @override
  bool get isSupported => true;
  @override
  CleanerStatus status = CleanerStatus.off;
  @override
  void start() => status = CleanerStatus.cleaning;
  @override
  void stop() => status = CleanerStatus.off;
  @override
  Duration get slowest => Duration.zero;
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

  testWidgets('levels and limits survive a rebuilt connection', (tester) async {
    await bothJoin();
    final sources = await a.shareSources();
    await a.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
    );
    var levels = 0;
    final errors = <Object>[];
    final listening = a.microphoneLevel.listen(
      (_) => levels++,
      onError: errors.add,
    );
    await a.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'a is reconnecting',
      () => a.state.value.phase == CallPhase.reconnecting,
    );
    // Nothing can be measured or changed while there is no connection.
    var height = 700;
    while (a.state.value.phase == CallPhase.reconnecting) {
      await a.limitShare(ShareLimits(maxHeight: height++));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    levels = 0;
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(errors, isEmpty);
    expect(levels, greaterThan(40));
    await listening.cancel();
  });

  testWidgets('closing the microphone stops sound, not the level', (
    tester,
  ) async {
    await bothJoin();
    await _until('b sees a talking', () => b.other!.isTalking);
    await a.setMicrophoneOpen(false);
    await _until('b sees a silent', () => !b.other!.isTalking);
    expect(b.other!.isMuted, isFalse);
    expect(a.me!.isEncrypted, isTrue);
    // Voice activation needs the level to know when to open it.
    expect(
      await a.microphoneLevel
          .firstWhere((level) => level > 0.01)
          .timeout(const Duration(seconds: 5)),
      greaterThan(0.01),
    );
    await a.setMicrophoneOpen(true);
    await _until('b sees a talking again', () => b.other!.isTalking);
  });

  testWidgets('joining for push to talk never opens the microphone', (
    tester,
  ) async {
    await b.join(_access(1));
    var wasHeard = false;
    b.state.addListener(() => wasHeard |= b.other?.isTalking ?? false);
    await a.join(_access(0), microphoneOpen: false);
    await _until('b hears a encrypted', () => b.other?.isEncrypted ?? false);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(wasHeard, isFalse);
    expect(b.other!.isMuted, isFalse);
    await a.setMicrophoneOpen(true);
    await _until('b sees a talking', () => wasHeard);
  });

  testWidgets('every way to take noise out lets the voice through', (
    tester,
  ) async {
    await bothJoin();
    expect(a.builtInNoiseRemoval, isFalse);
    await _until(
      'the strong one runs',
      () => a.noiseRemoval.cleaner.status == CleanerStatus.cleaning,
    );
    var levels = 0;
    final listening = a.microphoneLevel.listen((_) => levels++);
    for (final (choice, isBuiltIn) in [
      (NoiseSuppression.builtIn, true),
      (NoiseSuppression.off, false),
      (NoiseSuppression.strong, false),
    ]) {
      await a.setNoiseSuppression(choice);
      expect(a.builtInNoiseRemoval, isBuiltIn);
      levels = 0;
      final sent = await _voiceSent(a, const Duration(seconds: 3));
      // Silence takes a few packets too. See the test about muting.
      final packets = sent.fold(0, (sum, now) => sum + now.packets);
      expect(packets, greaterThan(50), reason: '$choice');
      expect(levels, greaterThan(100), reason: '$choice');
      expect(b.other!.isEncrypted, isTrue, reason: '$choice');
    }
    expect(a.noiseRemoval.cleaner.slowest, greaterThan(Duration.zero));
    await listening.cancel();
  });

  testWidgets('changing the noise suppression never opens the microphone', (
    tester,
  ) async {
    await b.join(_access(1));
    var wasHeard = false;
    b.state.addListener(() => wasHeard |= b.other?.isTalking ?? false);
    await a.join(_access(0), microphoneOpen: false);
    await _until('b hears a encrypted', () => b.other?.isEncrypted ?? false);
    for (final choice in NoiseSuppression.values) {
      await a.setNoiseSuppression(choice);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    await a.setMuted(true);
    await a.setMicrophoneOpen(true);
    await a.setNoiseSuppression(NoiseSuppression.builtIn);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(wasHeard, isFalse);
    await a.setMuted(false);
    await _until('b sees a talking', () => wasHeard);
  });

  testWidgets('a device that is too slow goes over to the built-in one', (
    tester,
  ) async {
    final cleaner = _FakeCleaner();
    a = LiveKitCallService(cleaner: cleaner);
    await bothJoin();
    expect(a.builtInNoiseRemoval, isFalse);
    cleaner.status = CleanerStatus.tooSlow;
    await _until('the built-in one runs', () => a.builtInNoiseRemoval);
    await _until('b sees a talking', () => b.other!.isTalking);
  });

  testWidgets('leaving while the microphone opens again closes it', (
    tester,
  ) async {
    await bothJoin();
    final microphone = a.microphone!;
    final changing = a.setNoiseSuppression(NoiseSuppression.builtIn);
    await a.leave();
    await changing;
    expect(microphone.mediaStreamTrack.enabled, isFalse);
    expect(microphone.isActive, isFalse);
    expect(a.state.value.phase, CallPhase.idle);
  });

  testWidgets('gives the microphone level about every 20 ms', (tester) async {
    // Listening may start before the call.
    var levels = 0;
    final listening = a.microphoneLevel.listen((_) => levels++);
    await bothJoin();
    for (final isMuted in [false, true]) {
      await a.setMuted(isMuted);
      levels = 0;
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(levels, inInclusiveRange(80, 120), reason: 'muted: $isMuted');
    }
    await listening.cancel();
    levels = 0;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(levels, 0);
    expect(await a.microphoneLevel.first, isNonNegative);
  });

  testWidgets('deafens, sets a volume and measures the delay', (tester) async {
    await bothJoin();
    await a.setVolume(a.other!, 0.5);
    expect(a.other!.volume, 0.5);
    await a.setDeafened(true);
    expect(a.state.value.isDeafened, isTrue);
    await _until('others see a muted', () => b.other!.isMuted);
    await a.setDeafened(false);
    await _until('others see a unmuted', () => !b.other!.isMuted);
    await _until('the delay is known', () => a.state.value.delay != null);
    expect(a.state.value.delay, lessThan(const Duration(milliseconds: 100)));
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

  testWidgets('leaving while joining cancels it', (tester) async {
    await b.join(_access(1));
    for (final wait in [0, 5, 20, 60, 150, 400]) {
      final joining = a.join(_access(0));
      await Future<void>.delayed(Duration(milliseconds: wait));
      await a.leave();
      await joining;
      expect(a.state.value.phase, CallPhase.idle, reason: 'after $wait ms');
      expect(a.room, isNull, reason: 'after $wait ms');
    }
    await _until('b sees nobody', () => b.other == null);
  });

  testWidgets('leaving before the microphone opens closes it again', (
    tester,
  ) async {
    final slow = _SlowMicrophone();
    final c = LiveKitCallService(openMicrophone: slow.open);
    final joining = c.join(_access(0));
    await slow.isAsked.future;
    await c.leave();
    slow.mayOpen.complete();
    await joining;
    expect(c.state.value.phase, CallPhase.idle);
    expect(slow.microphone!.isStopped, isTrue);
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

  testWidgets('a mute by someone else outlasts being deafened', (tester) async {
    await bothJoin();
    await a.setDeafened(true);
    // What the kit does when the media server says that a moderator muted them.
    await a.room!.localParticipant!.audioTrackPublications.single.mute();
    await a.setDeafened(false);
    expect(a.state.value.isMuted, isTrue);
    await a.setMuted(false);
    expect(a.state.value.isMuted, isFalse);
  });

  for (final (name, readCodec) in [
    ('not allowed', (Track? _) async => 'red'),
    ('unknown', (Track? _) async => throw StateError('No statistics')),
  ]) {
    testWidgets('checks codecs again when a share starts: $name', (
      tester,
    ) async {
      await bothJoin();
      a.encryption!.readCodec = readCodec;
      final sources = await b.shareSources();
      await b.startShare(
        sources.firstWhere((source) => source.kind == ShareKind.screen),
        frameRate: 30,
      );
      await _until(
        'a leaves by itself',
        () => a.state.value.phase == CallPhase.idle,
      );
      expect(a.state.value.notice, contains('Encryption'));
    });
  }

  testWidgets('checks codecs again when a share stops', (tester) async {
    await bothJoin();
    final sources = await b.shareSources();
    await b.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
    );
    await _until(
      'a sees the share',
      () => a.state.value.shares.any((share) => share.isEncrypted),
    );
    a.encryption!.readCodec = (_) async => 'red';
    await b.stopShare();
    await _until(
      'a leaves by itself',
      () => a.state.value.phase == CallPhase.idle,
    );
  });

  testWidgets('a limit set during a share makes it smaller', (tester) async {
    await bothJoin();
    final sources = await a.shareSources();
    await a.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
    );
    Future<num> receivedHeight() async {
      final track = b.room!.remoteParticipants.values
          .expand((person) => person.videoTrackPublications)
          .firstOrNull
          ?.track;
      return (await track?.getReceiverStats())?.frameHeight ?? 0;
    }

    Future<void> untilHeight(bool Function(num height) isRight) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (!isRight(await receivedHeight())) {
        if (DateTime.now().isAfter(deadline)) fail('Wrong height');
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    await untilHeight((height) => height > 720);
    await a.limitShare(const ShareLimits(maxHeight: 720, maxKbps: 2000));
    await untilHeight((height) => height > 0 && height <= 720);
    await a.limitShare(const ShareLimits());
    await untilHeight((height) => height > 720);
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
