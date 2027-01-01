// Runs real calls through a real media server. See ../README.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
// ignore: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/src/internal/events.dart' show SignalOfferEvent;
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/encryption_status.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_access.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/overdue.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/steady_recording.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/comings_and_goings.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

import '../test/voice_input/fake_microphone.dart';
import 'plain_connection.dart';
import 'silent_player.dart';
import 'two_microphones.dart';

final _server = Platform.environment['NULL9_TEST_SERVER'] ?? '';
final _tokens = [
  Platform.environment['NULL9_TEST_TOKEN_A'] ?? '',
  Platform.environment['NULL9_TEST_TOKEN_B'] ?? '',
];

CallAccess _access(int person, {String key = 'integration test key'}) =>
    CallAccess.parse(server: _server, token: _tokens[person], testKey: key);

Matcher _saying(String words) => throwsA(
  isA<CallException>().having((e) => e.message, 'message', contains(words)),
);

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

  /// What the media library says about the sound it receives.
  Future<List<Map<dynamic, dynamic>>> incomingVoice() async => [
    for (final person in room!.remoteParticipants.values)
      for (final publication in person.audioTrackPublications)
        for (final report
            in await publication.track?.receiver?.getStats() ?? const [])
          if (report.type == 'inbound-rtp') report.values,
  ];

  /// The same, but for the whole connection. This also counts sound that belongs
  /// to none of the tracks we know.
  Future<double> allEnergy() async {
    // ignore: invalid_use_of_internal_member
    final reports = await room!.engine.subscriber!.pc.getStats();
    return reports
        .where((r) => r.type == 'inbound-rtp' && r.values['kind'] == 'audio')
        .fold<double>(
          0,
          (sum, r) => sum + ((r.values['totalAudioEnergy'] as num?) ?? 0),
        );
  }

  /// Changes each offer from the server before the app sees it.
  void changeOffers(String Function(String sdp) change) {
    // ignore: invalid_use_of_internal_member
    room!.engine.signalClient.events.on<SignalOfferEvent>((event) {
      event.sd.sdp = change(event.sd.sdp!);
    });
  }

  String get ownMicrophone => room!
      .localParticipant!
      .audioTrackPublications
      .single
      .track!
      .mediaStreamTrack
      .id!;

  CallPerson? get other =>
      state.value.people.where((person) => !person.isMe).firstOrNull;
  CallPerson? get me =>
      state.value.people.where((person) => person.isMe).firstOrNull;
}

/// A token with `room` set to `test` and `roomAdmin` to true, for the tests in which
/// the server takes away a permission. They are left out without one.
final _admin = Platform.environment['NULL9_TEST_ADMIN'] ?? '';

/// Sets what someone may send, as the Null9 server does for a moderator.
Future<void> _allow(LiveKitCallService person, List<String> sources) async {
  final client = HttpClient();
  final request = await client.postUrl(
    Uri.parse(
      '${_server.replaceFirst('ws', 'http')}'
      '/twirp/livekit.RoomService/UpdateParticipant',
    ),
  );
  request.headers
    ..set(HttpHeaders.authorizationHeader, 'Bearer $_admin')
    ..contentType = ContentType.json;
  request.write(
    jsonEncode({
      'room': 'test',
      'identity': person.room!.localParticipant!.identity,
      'permission': {
        'can_subscribe': true,
        'can_publish': sources.isNotEmpty,
        'can_publish_sources': sources,
      },
    }),
  );
  final response = await request.close();
  expect(response.statusCode, HttpStatus.ok);
  client.close();
}

/// Leaves everything as it is.
class _NoEncryption extends E2EEManager {
  _NoEncryption(super.keyProvider);

  @override
  Future<void> setup(Room room) async {}
}

/// Someone who sends plain sound and tells the server that it is encrypted.
Future<Room> _joinWithoutEncrypting(String token) async {
  final encryption = await CallEncryption.withTestKey('integration test key');
  final room = Room(
    roomOptions: RoomOptions(
      encryption: E2EEOptions(keyProvider: encryption.keyProvider),
    ),
  );
  // ignore: invalid_use_of_internal_member
  room.engine.setE2eeManager(_NoEncryption(encryption.keyProvider));
  await room.connect(_server, token, connectOptions: plainConnection);
  await room.localParticipant!.publishAudioTrack(
    await LocalAudioTrack.create(),
  );
  return room;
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

/// A real microphone that takes as long to stop as the test says.
class _SlowToStop extends GatedMicrophone {
  _SlowToStop(this.microphone, bool Function() isAllowed, this.wait)
    : super(microphone.mediaStream, microphone.mediaStreamTrack, isAllowed) {
    // It also has the second recording, which nothing else would stop.
    addTearDown(microphone.stop);
  }

  final GatedMicrophone microphone;
  final Future<void> wait;

  @override
  Future<bool> stop() async {
    await wait;
    return super.stop();
  }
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

class _FakeAccess implements MicrophoneAccess {
  MicrophoneProblem? problem;

  /// What the person answers, if not what is already known.
  MicrophoneProblem? onAsk;
  Completer<void>? holdAsk;
  var askCount = 0;
  var settingsCount = 0;
  var canOpenSettings = true;

  @override
  Future<MicrophoneProblem?> ask() async {
    askCount++;
    await holdAsk?.future;
    if (onAsk case final answer?) {
      problem = answer;
      onAsk = null;
    }
    return problem;
  }

  @override
  Future<MicrophoneProblem?> look() async => problem;

  @override
  Future<bool> openSettings() async {
    settingsCount++;
    return canOpenSettings;
  }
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
    // Long enough for the server to send its own silence in a's place, and for the app
    // to call it a problem, which it is not.
    await Future<void>.delayed(Overdue.patience + const Duration(seconds: 3));
    expect(b.state.value.overdue, isEmpty);
    await a.setMuted(false);
    await _until(
      'b hears a again',
      () => !b.other!.isMuted && b.other!.isEncrypted,
    );
    await a.leave();
    expect(a.state.value.phase, CallPhase.idle);
    await _until('b sees a gone', () => b.other == null);
  });

  group('with a key for each person,', () {
    /// The same for everyone, but different for each person and epoch.
    Map<String, Uint8List> keys(int epoch, [List<String>? people]) => {
      for (final person in people ?? ['ana', 'ben'])
        person: Uint8List(32)..setAll(0, '$person-$epoch-secret'.codeUnits),
    };

    LiveKitCallService service(String me, [Map<String, Uint8List>? first]) =>
        LiveKitCallService(
          prepareEncryption: (_) async {
            final encryption = await CallEncryption.withKeyForEach(me);
            final now = first ?? keys(0);
            if (now.isNotEmpty) encryption.keys!.load(0, now);
            return encryption;
          },
        );
    setUp(() {
      a = service('ana');
      b = service('ben');
    });

    testWidgets('both hear each other through 20 key changes', (tester) async {
      await bothJoin();
      final heard = <bool>[];
      for (var epoch = 1; epoch <= 20; epoch++) {
        a.encryption!.keys!.load(epoch, keys(epoch));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        b.encryption!.keys!.load(epoch, keys(epoch));
        a.encryption!.keys!.everyoneHas(epoch);
        b.encryption!.keys!.everyoneHas(epoch);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        heard.add(a.other!.isEncrypted && b.other!.isEncrypted);
      }
      expect(heard, everyElement(isTrue));
    });

    testWidgets('nothing leaves before there is a key', (tester) async {
      a = service('ana', const {});
      Future<num> sent() async => (await reportsOf(a.room!))
          .where((report) => report.type == 'outbound-rtp')
          .fold<num>(0, (sum, one) => sum + (one.values['packetsSent'] as num));
      Future<void> expectNothing(String when, int tracks) async {
        await _until('$when is ready to send', () {
          final all = a.room!.localParticipant!.trackPublications.values;
          return all.length == tracks &&
              all.every((one) => one.track?.sender != null);
        });
        for (var i = 0; i < 20; i++) {
          expect(await sent(), 0, reason: when);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      await a.join(_access(0));
      await expectNothing('the microphone', 1);
      await a.room!.localParticipant!.publishAudioTrack(
        await GatedMicrophone.open(() => false),
      );
      await expectNothing('another one on the same connection', 2);
      final source = (await a.shareSources()).firstWhere(
        (source) => source.kind == ShareKind.screen,
      );
      final share = (await GatedScreen.open(
        ScreenShareCaptureOptions(sourceId: source.id, maxFrameRate: 30),
        () => false,
      ))!;
      addTearDown(share.stop);
      final ofShare = a.encryption!.sendWith(
        'watch:g',
        onChanged: () {},
        onFailed: () {},
      );
      a.encryption!.useFor(share, ofShare);
      await a.room!.localParticipant!.publishVideoTrack(
        share,
        publishOptions: const VideoPublishOptions(
          videoCodec: 'vp8',
          simulcast: false,
        ),
      );
      await expectNothing('a share', 3);
      final rebuilt = a.room!.createListener().waitFor<RoomReconnectedEvent>(
        duration: const Duration(seconds: 20),
      );
      await a.room!.sendSimulateScenario(fullReconnect: true);
      await rebuilt;
      await expectNothing('a rebuilt connection', 3);

      a.encryption!.keys!.load(0, keys(0));
      ofShare.keys.load(0, keys(50, ['watch:g']));
      await _until('it sends once there is a key', () => a.me!.isEncrypted);
      expect(await sent(), greaterThan(0));
    });

    testWidgets('a share with keys of its own opens only with those', (
      tester,
    ) async {
      Map<String, Uint8List> own(int epoch) => keys(epoch + 50, ['watch:g']);
      RemoteTrackPublication<RemoteTrack>? share() => a
          .room!
          .remoteParticipants
          .values
          .firstOrNull
          ?.videoTrackPublications
          .where((one) => one.name == 'watch:g')
          .firstOrNull;
      Future<num> count(String what) async => [
        for (final report
            in await share()?.track?.receiver?.getStats() ??
                const <rtc.StatsReport>[])
          if (report.type == 'inbound-rtp') report.values[what] as num? ?? 0,
      ].fold<num>(0, (sum, one) => sum + one);
      Future<void> untilMoreThan(String what, num before) async {
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (await count(what) <= before) {
          if (DateTime.now().isAfter(deadline)) fail('No more $what');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      await bothJoin();
      final sent = b.encryption!.sendWith(
        'watch:g',
        onChanged: () {},
        onFailed: () => fail('The share could not be encrypted.'),
      );
      sent.keys.load(0, own(0));
      final source = (await b.shareSources()).firstWhere(
        (source) => source.kind == ShareKind.screen,
      );
      final track = (await GatedScreen.open(
        ScreenShareCaptureOptions(sourceId: source.id, maxFrameRate: 30),
        () => true,
      ))!;
      addTearDown(track.stop);
      b.encryption!.useFor(track, sent);
      await b.room!.localParticipant!.publishVideoTrack(
        track,
        publishOptions: const VideoPublishOptions(
          name: 'watch:g',
          videoCodec: 'vp8',
          simulcast: false,
        ),
      );
      track.mediaStreamTrack.enabled = true;

      // Someone in the call who does not watch gets it all, and can't open it.
      await untilMoreThan('packetsReceived', 50);
      expect(await count('framesDecoded'), 0);
      expect(a.encryption!.isWorkingOn(share()!), isFalse);

      final received = a.encryption!.receiveWith(
        'watch:g',
        sender: b.room!.localParticipant!.identity,
        source: TrackSource.screenShareVideo,
      )..load(0, own(0));
      await share()!.unsubscribe();
      await _until('it is gone', () => share()?.track == null);
      await share()!.subscribe();
      await _until('a can open it', () {
        final it = share();
        return it != null && a.encryption!.isWorkingOn(it);
      });
      await untilMoreThan('framesDecoded', 0);

      // Neither kind of key change touches the other.
      a.encryption!.keys!.load(1, keys(1));
      b.encryption!.keys!
        ..load(1, keys(1))
        ..everyoneHas(1);
      received.load(3, own(3));
      sent.keys
        ..load(3, own(3))
        ..everyoneHas(3);
      await _until('b sends with the new key', () => sent.isUsing(3));
      await untilMoreThan('framesDecoded', await count('framesDecoded') + 5);
      expect(a.other!.isEncrypted && b.other!.isEncrypted, isTrue);

      // Left out of the next one.
      sent.keys
        ..load(4, own(4))
        ..everyoneHas(4);
      await _until(
        'a can no longer open it',
        () => !a.encryption!.isWorkingOn(share()!),
      );
      a.encryption!.stopReceiving('watch:g');
      await _until('it is gone', () => share()?.track == null);
      final voice = a.room!.remoteParticipants.values.single;
      expect(
        a.encryption!.isWorkingOn(voice.audioTrackPublications.single),
        isTrue,
      );
    });

    testWidgets('someone left out of the new keys hears nothing', (
      tester,
    ) async {
      await bothJoin();
      a.encryption!.keys!
        ..load(1, keys(1, ['ana']))
        ..everyoneHas(1);
      await _until('b no longer hears a', () => !b.other!.isEncrypted);
    });

    testWidgets('a wrong new key plays nothing, and the right one repairs it', (
      tester,
    ) async {
      await bothJoin();
      a.encryption!.keys!
        ..load(1, keys(1))
        ..everyoneHas(1);
      b.encryption!.keys!.load(1, {
        ...keys(1),
        'ana': Uint8List(32)..setAll(0, 'wrong'.codeUnits),
      });
      await _until('b no longer hears a', () => !b.other!.isEncrypted);
      await _until(
        'b is told of the problem',
        () => b.state.value.overdue.contains(b.other!.id),
      );
      expect(a.state.value.overdue, isEmpty);

      a.encryption!.keys!
        ..load(2, keys(2))
        ..everyoneHas(2);
      b.encryption!.keys!.load(2, keys(2));
      await _until('b hears a again', () => b.other!.isEncrypted);
      expect(b.state.value.overdue, isEmpty);
    });

    // Their shares have keys of their own. `watch_share_test.dart` has the same for those.
    testWidgets('hears people again who come back', (tester) async {
      await a.join(_access(0));
      for (var i = 0; i < 3; i++) {
        await b.join(_access(1));
        await _until('a hears b', () => a.other?.isEncrypted ?? false);
        await b.leave();
        await _until('b is gone', () => a.other == null);
      }
    });

    testWidgets('what worked for one person says nothing about the next', (
      tester,
    ) async {
      String? receiver() => a
          .room!
          .remoteParticipants
          .values
          .firstOrNull
          ?.audioTrackPublications
          .firstOrNull
          ?.track
          ?.receiver
          ?.receiverId;
      await bothJoin();
      final before = receiver();
      await b.leave();
      await _until('b is gone', () => a.other == null);
      // The server uses a receiver again once both sides agree that it is free.
      await Future<void>.delayed(const Duration(seconds: 2));

      b = service('ben', {
        ...keys(0),
        'ben': Uint8List(32)..setAll(0, 'someone else'.codeUnits),
      });
      await b.join(_access(1));
      await _until('the next one is there', () => receiver() != null);
      expect(receiver(), before, reason: 'Otherwise this tests nothing.');
      var wasOpen = false;
      a.state.addListener(() => wasOpen |= a.other?.isEncrypted ?? false);
      await Future<void>.delayed(const Duration(seconds: 6));
      expect(wasOpen || a.other!.isEncrypted, isFalse);

      a.encryption!.keys!.load(1, keys(1));
      b.encryption!.keys!
        ..load(1, keys(1))
        ..everyoneHas(1);
      await _until(
        'a hears them with the right key',
        () => a.other!.isEncrypted,
      );
    });
  });

  group('a device that stalls is no encryption problem:', () {
    testWidgets('the microphone', (tester) async {
      await withStalled('source', () async {
        await a.join(_access(0));
        await b.join(_access(1));
        await _until(
          'both know that no sound comes',
          () =>
              a.me!.isSilent &&
              b.me!.isSilent &&
              (a.other?.isSilent ?? false) &&
              (b.other?.isSilent ?? false),
        );
        expect(a.other!.isEncrypted || b.other!.isEncrypted, isFalse);
        // Longer than the check of someone's encryption may take.
        await Future<void>.delayed(const Duration(seconds: 6));
        for (final one in [a, b]) {
          expect(one.state.value.overdue, isEmpty);
          expect(
            EncryptionStatus.of(one.state.value).step,
            isNot(anyOf(EncryptionStep.failing, EncryptionStep.encrypted)),
          );
        }
      });
      await _until(
        'both hear each other',
        () => [
          a.me!,
          a.other!,
          b.me!,
          b.other!,
        ].every((person) => person.isEncrypted && !person.isSilent),
      );
    });

    testWidgets('the speaker', (tester) async {
      await bothJoin();
      await withStalled('sink', () async {
        var wasClosed = false;
        void look() => wasClosed |= !a.other!.isEncrypted;
        a.state.addListener(look);
        await Future<void>.delayed(const Duration(seconds: 7));
        expect(wasClosed, isFalse);
        a.state.removeListener(look);
        await b.leave();
        await _until('b is gone', () => a.other == null);
        await b.join(_access(1));
        await Future<void>.delayed(const Duration(seconds: 5));
      });
      await _until(
        'both hear each other',
        () => a.other!.isEncrypted && b.other!.isEncrypted,
      );
      final before = await a.allEnergy();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await a.allEnergy(), greaterThan(before));
    });
  }, skip: !Platform.isLinux);

  /// Checks that every packet of talking has the one size that [sound] stands for.
  Future<void> expectOneSize([VoiceSound sound = const VoiceSound()]) async {
    // The size settles once the connection knows how much it can carry.
    await Future<void>.delayed(const Duration(seconds: 5));
    final sent = await _voiceSent(a, const Duration(seconds: 5));
    final packets = sent.fold(0, (sum, now) => sum + now.packets);
    expect(packets, greaterThan(200), reason: 'The microphone hears nothing');
    // Pauses take a few packets too, which all have one size of their own. So there are
    // two sizes, and every look must add up to whole packets of those.
    const inPause = 31;
    // Encryption adds 30 bytes to a packet, of which there are 50 a second.
    final talking = sound.kbps * 1000 ~/ 8 ~/ 50 + 30;
    expect(sent.map((now) => now.bytes / now.packets).reduce(max), talking);
    for (final now in sent) {
      expect(
        // There are no pauses in music.
        sound.isForMusic
            ? now.bytes - talking * now.packets
            : (now.bytes - inPause * now.packets) % (talking - inPause),
        0,
        reason: '$now, where a packet of talking has $talking bytes',
      );
    }
  }

  Future<void> rebuildConnection() async {
    await a.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'a is reconnecting',
      () => a.state.value.phase == CallPhase.reconnecting,
    );
    await _until('a is back', () => a.me?.isEncrypted ?? false);
  }

  testWidgets('packet sizes say nothing about the voice', (tester) async {
    await bothJoin();
    await expectOneSize();
    await rebuildConnection();
    await expectOneSize();
  });

  for (final mode in SoundMode.values) {
    testWidgets('packets keep one size with every sound: ${mode.name}', (
      tester,
    ) async {
      final low = VoiceSound(mode: mode, kbps: VoiceSound.least);
      final high = VoiceSound(mode: mode, kbps: VoiceSound.most);
      await a.setSound(low);
      await bothJoin();
      final track = a.ownMicrophone;
      await expectOneSize(low);
      await a.setSound(high);
      await expectOneSize(high);
      expect(a.ownMicrophone, track, reason: 'Nothing is sent anew for it');
      await rebuildConnection();
      await expectOneSize(high);
      expect(b.other!.isEncrypted, isTrue);
    });
  }

  testWidgets('goes over to music and back during a call', (tester) async {
    Future<String> settings() async {
      final reports = await a.microphone!.sender!.getStats();
      return reports.firstWhere((r) => r.type == 'codec').values['sdpFmtpLine']
          as String;
    }

    Future<int> packetsPerSecond() async {
      final sent = await _voiceSent(a, const Duration(seconds: 3));
      return sent.fold(0, (sum, now) => sum + now.packets) ~/ 3;
    }

    a = LiveKitCallService(cleaner: _FakeCleaner());
    await bothJoin();
    final cleaner = a.noiseRemoval.cleaner;
    expect(cleaner.status, CleanerStatus.cleaning);
    const music = VoiceSound(mode: SoundMode.music, kbps: 128);
    await a.setSound(music);
    expect(a.state.value.isForMusic, isTrue);
    expect(cleaner.status, CleanerStatus.off);
    expect(a.builtInNoiseRemoval, isFalse);
    await _until('b still hears a', () => b.other!.isTalking);
    await expectOneSize(music);
    expect(await settings(), allOf(contains('cbr=1'), isNot(contains('dtx'))));
    // Closed, it still sends, but little.
    await a.setMuted(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    final quiet = await _voiceSent(a, const Duration(seconds: 3));
    for (final now in quiet) {
      expect(now.bytes / now.packets, lessThan(50));
    }
    expect(b.other!.isMuted, isTrue);
    await a.setMuted(false);
    await _until('b hears a again', () => b.other!.isTalking);
    await expectOneSize(music);

    await a.setSound(const VoiceSound());
    expect(a.state.value.isForMusic, isFalse);
    expect(cleaner.status, CleanerStatus.cleaning);
    await expectOneSize();
    expect(await settings(), allOf(contains('cbr=1'), contains('usedtx=1')));
    await a.setMuted(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await packetsPerSecond(), lessThan(10));
  });

  testWidgets('almost nothing is sent while muted', (tester) async {
    await bothJoin();
    await a.setMuted(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    final sent = await _voiceSent(a, const Duration(seconds: 4));
    // Talking takes 200 packets. Quiet still takes a few, all alike.
    expect(sent.fold(0, (sum, now) => sum + now.packets), lessThan(40));
  });

  group('when the phone rings,', () {
    /// How many packets of a's voice leave in a second.
    Future<int> sentInOneSecond() async => (await _voiceSent(
      a,
      const Duration(seconds: 1),
    )).fold<int>(0, (sum, now) => sum + now.packets);

    /// Whether b's sound is played to a.
    bool hears() => a
        .room!
        .remoteParticipants
        .values
        .single
        .audioTrackPublications
        .single
        .track!
        .mediaStreamTrack
        .enabled;

    Future<void> ring() async {
      a.makeWay();
      expect(a.state.value.phone.isBusy, isTrue);
      expect(a.state.value.isMicrophoneOpen, isFalse);
      expect(a.microphone!.mediaStreamTrack.enabled, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await sentInOneSecond(), lessThan(12));
      await _until('b sees a muted', () => b.other!.isMuted);
    }

    testWidgets('the microphone closes and stays closed', (tester) async {
      await bothJoin();
      await _until('a hears b', hears);
      await ring();
      expect(a.state.value.isDeafened, isTrue);
      // Nothing opens anything before the phone is free.
      await a.setMuted(false);
      await a.setDeafened(false);
      await a.setMicrophoneOpen(true);
      expect(a.state.value.isMicrophoneOpen, isFalse);
      expect(a.state.value.isDeafened, isTrue);
      expect(hears(), isFalse);

      final clock = Stopwatch()..start();
      await a.endWay();
      expect(a.state.value.isDeafened, isFalse);
      await _until('a hears b again', hears);
      expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(a.state.value.isMuted, isTrue);
      expect(await sentInOneSecond(), lessThan(12));
    });

    testWidgets('"Unmute" opens it, and ends the sentence', (tester) async {
      await bothJoin();
      await ring();
      await a.endWay();
      expect(a.state.value.phone.microphone, PhoneMicrophone.closed);
      // That says nothing about the microphone.
      await a.setDeafened(true);
      await a.setDeafened(false);
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.phone.microphone, PhoneMicrophone.closed);
      await a.setMuted(false);
      expect(a.state.value.phone.microphone, PhoneMicrophone.asItWas);
      await _until('b hears a again', () => b.other!.isTalking);
    });

    testWidgets('it opens by itself only after its sound', (tester) async {
      await bothJoin();
      await ring();
      final sign = Completer<void>();
      final ending = a.endWay(opensAfter: () => sign.future);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(a.state.value.isMuted, isTrue);
      sign.complete();
      await ending;
      expect(a.state.value.isMuted, isFalse);
      expect(a.state.value.phone.microphone, PhoneMicrophone.openAgain);
      await _until('b hears a again', () => b.other!.isTalking);
    });

    testWidgets('it never opens one that was closed before', (tester) async {
      await bothJoin();
      await a.setMuted(true);
      await ring();
      await a.endWay(opensAfter: () async => fail('It has to stay closed.'));
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.phone.microphone, PhoneMicrophone.asItWas);
    });

    testWidgets('nor for someone who was deafened', (tester) async {
      await bothJoin();
      await a.setDeafened(true);
      await ring();
      await a.endWay(opensAfter: () async => fail('It has to stay closed.'));
      expect(a.state.value.isDeafened, isTrue);
      expect(a.state.value.isMuted, isTrue);
    });

    testWidgets('nor when the app is not sure', (tester) async {
      await bothJoin();
      for (final change in <Future<void> Function()>[
        // A moderator muted them, or ended that.
        () => a.setMuted(true),
        // Another microphone.
        () async => a.useMicrophone((await a.microphones()).first),
      ]) {
        await ring();
        await change();
        await a.endWay(opensAfter: () async => fail('It has to stay closed.'));
        expect(a.state.value.isMuted, isTrue);
        await a.setMuted(false);
        await _until('b hears a again', () => b.other!.isTalking);
      }
    });

    testWidgets('nor when they mute themselves during its sound', (
      tester,
    ) async {
      await bothJoin();
      await ring();
      await a.endWay(opensAfter: () => a.setMuted(true));
      expect(a.state.value.isMuted, isTrue);
      await a.setMuted(false);
      await ring();
      // The phone rings once more.
      await a.endWay(opensAfter: () async => a.makeWay());
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.phone.isBusy, isTrue);
    });

    testWidgets('nor after a moderator took it away', (tester) async {
      await bothJoin();
      await ring();
      await _allow(a, const []);
      await _until('a may not speak', () => !a.state.value.maySpeak);
      await _allow(a, const ['MICROPHONE']);
      await _until('a may speak', () => a.state.value.maySpeak);
      await a.endWay(opensAfter: () async => fail('It has to stay closed.'));
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.phone.microphone, PhoneMicrophone.asItWas);
    }, skip: _admin.isEmpty);

    testWidgets('a shared screen stays black until they go on', (tester) async {
      await bothJoin();
      final sources = await a.shareSources();
      await a.startShare(
        sources.firstWhere((source) => source.kind == ShareKind.screen),
        frameRate: 30,
      );
      // A track that isn't enabled sends black pictures.
      bool isOpen() => a
          .room!
          .localParticipant!
          .videoTrackPublications
          .single
          .track!
          .mediaStreamTrack
          .enabled;
      await _until(
        'b gets the encrypted share',
        () =>
            isOpen() && b.state.value.shares.any((share) => share.isEncrypted),
      );
      a.makeWay();
      expect(isOpen(), isFalse);
      a.goOnSharing();
      expect(isOpen(), isFalse);
      await a.endWay();
      // Whatever looks at the call again must not open it.
      await a.setMuted(false);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(a.state.value.phone.isShareHeld, isTrue);
      expect(isOpen(), isFalse);
      a.goOnSharing();
      expect(a.state.value.phone.isShareHeld, isFalse);
      expect(isOpen(), isTrue);
      await a.stopShare();
    });

    testWidgets('a call that is being joined begins closed', (tester) async {
      await b.join(_access(1));
      final joining = a.join(_access(0));
      a.makeWay();
      expect(a.state.value.isMuted, isTrue);
      await joining;
      expect(a.state.value.isMicrophoneOpen, isFalse);
      expect(a.state.value.isDeafened, isTrue);
      await a.endWay();
      expect(a.state.value.isDeafened, isFalse);
      expect(a.state.value.phone.microphone, PhoneMicrophone.closed);
      await a.leave();
      expect(a.state.value.phone, const PhoneBreak());
    });
  });

  testWidgets('lost voice is sent again, both ways', (tester) async {
    await bothJoin();
    final nack = RegExp(r'^a=rtcp-fb:111 nack\r?$', multiLine: true);
    for (final (name, way) in [
      // ignore: invalid_use_of_internal_member
      ('to the server', a.room!.engine.publisher!.pc),
      // ignore: invalid_use_of_internal_member
      ('from the server', b.room!.engine.subscriber!.pc),
    ]) {
      final ours = await way.getLocalDescription();
      final servers = await way.getRemoteDescription();
      expect(ours!.sdp, contains(nack), reason: name);
      expect(servers!.sdp, contains(nack), reason: name);
    }
  });

  testWidgets('someone with another test key is never played', (tester) async {
    await a.join(_access(0));
    await b.join(_access(1, key: 'some other test key'));
    await _until('they see each other', () => a.other != null);
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(a.other!.isEncrypted, isFalse);
    expect(b.other!.isEncrypted, isFalse);
  });

  testWidgets('the media server has no say in who is talking', (tester) async {
    await a.join(_access(0));
    await b.join(_access(1, key: 'another test key'));
    var wasTalking = false;
    b.state.addListener(() => wasTalking |= b.other?.isTalking ?? false);
    // It does say so, but b can't decrypt anything of it.
    await _until(
      'the media server calls a talking',
      () => b.room!.remoteParticipants.values.firstOrNull?.isSpeaking ?? false,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(wasTalking, isFalse);
  });

  testWidgets('sees who is talking at any volume, and while deafened', (
    tester,
  ) async {
    await bothJoin();
    await _until('a sees themselves talking', () => a.me!.isTalking);
    for (final volume in [0.1, 0.0]) {
      await b.setVolume(b.other!, volume);
      await Future<void>.delayed(const Duration(seconds: 1));
      await _until('b sees a talking at $volume', () => b.other!.isTalking);
    }
    await b.setVolume(b.other!, 1);
    await b.setDeafened(true);
    await Future<void>.delayed(const Duration(seconds: 1));
    await _until('b sees a talking', () => b.other!.isTalking);
    await a.setMuted(true);
    await _until('both see a silent', () {
      return !b.other!.isTalking && !a.me!.isTalking;
    });
  });

  testWidgets('gets back sound that was lost while the connection was away', (
    tester,
  ) async {
    await a.join(_access(0));
    // The kit drops a track that arrives while the connection is away. Whether it does
    // depends on the timing, so the test loses the track itself.
    // ignore: invalid_use_of_internal_member
    final connection = a.room!.engine.subscriber!.pc;
    final receive = connection.onTrack!;
    var isLost = false;
    connection.onTrack = (event) {
      if (isLost || event.track.kind != 'audio') return receive(event);
      isLost = true;
    };
    await b.join(_access(1));
    await _until('the sound is lost', () => isLost);
    await _until('b hears a', () => b.other?.isEncrypted ?? false);
    // Nothing else may bring it back.
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(a.other?.isEncrypted, isFalse);

    await a.room!.sendSimulateScenario(signalReconnect: true);
    await _until('a hears b', () => a.other?.isEncrypted ?? false);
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

  testWidgets('leaving and coming back are heard, a lost connection is not', (
    tester,
  ) async {
    final voice = VoiceInput(
      calls: a,
      watcher: null,
      test: FakeTest(),
      recorder: MicrophoneRecorder(a),
      save: (_) async {},
    );
    final player = SilentPlayer();
    final sounds = CallSounds(voice: voice, player: player);
    addTearDown(() {
      sounds.dispose();
      voice.dispose();
    });
    Future<void> settle() => Future<void>.delayed(
      ComingsAndGoings.pause + const Duration(milliseconds: 500),
    );

    await b.join(_access(1));
    await a.join(_access(0));
    await _until('a sees b', () => a.other != null);
    await settle();
    expect(player.played, [Tone.join], reason: 'b was there already');

    for (final person in [a, b]) {
      await person.room!.sendSimulateScenario(fullReconnect: true);
      await _until(
        'the connection is lost',
        () => person.state.value.phase == CallPhase.reconnecting,
      );
      await _until(
        'it is back',
        () => person.state.value.phase == CallPhase.inCall && a.other != null,
      );
      await settle();
    }
    expect(player.played, [Tone.join]);

    await b.leave();
    await b.join(_access(1));
    await _until(
      'a hears b leave and come back',
      () => player.played.length == 3,
    );
    expect(player.played, [Tone.join, Tone.depart, Tone.arrive]);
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

  // Everyone in one program shares its recording, so with b here, b's microphone would hide
  // a missing level.
  testWidgets('the level goes on with every microphone here closed or muted', (
    tester,
  ) async {
    final devices = await addTwoMicrophones();
    await a.join(_access(0));
    await a.useMicrophone(devices.first);
    var levels = 0;
    final listening = a.microphoneLevel.listen((_) => levels++);
    Future<void> expectLevels(String when) async {
      // What was on its way still arrives.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      levels = 0;
      await _until('the level goes on, $when', () => levels > 50);
    }

    await expectLevels('open');
    for (var i = 0; i < 2; i++) {
      await a.setMicrophoneOpen(false);
      await expectLevels('closed');
      expect(a.state.value.isMicrophoneOpen, isFalse);
      await a.setMicrophoneOpen(true);
      await expectLevels('open again');
    }
    await a.setMuted(true);
    await expectLevels('muted');
    await a.useMicrophone(devices.last);
    await expectLevels('muted, with another microphone');
    expect(await microphonesInUse(), {devices.last.name});
    await a.setNoiseSuppression(NoiseSuppression.builtIn);
    await expectLevels('muted, with another noise suppression');
    await listening.cancel();
    await a.leave();
    expect(await microphonesInUse(), isEmpty);
  });

  // The kit's own numbers. The app takes a sound that stands still for a broken one.
  testWidgets('a closed microphone still counts as giving sound', (_) async {
    await a.join(_access(0));
    // ignore: invalid_use_of_internal_member
    final sending = a.room!.engine.publisher!.pc;
    Future<num> given() async => [
      for (final report in await sending.getStats())
        if (report.type == 'media-source' && report.values['kind'] == 'audio')
          report.values['totalSamplesDuration'] as num? ?? 0,
    ].single;
    // PulseAudio can take a moment before it gives the first sound.
    for (var i = 0; i < 200 && await given() == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await a.setMicrophoneOpen(false);
    await Future<void>.delayed(const Duration(seconds: 1));
    for (var i = 0; i < 3; i++) {
      final before = await given();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await given(), greaterThan(before + 0.5));
    }
  });

  testWidgets('leaving and joining again connects', (_) async {
    for (var i = 0; i < 3; i++) {
      await bothJoin();
      await a.leave();
      await b.leave();
    }
  });

  testWidgets('what keeps the recording going sends nothing', (tester) async {
    final stream = await rtc.navigator.mediaDevices.getUserMedia({
      'audio': true,
    });
    final recording = await SteadyRecording.start(stream);
    await Future<void>.delayed(const Duration(seconds: 3));
    final reports = await recording.connection.getStats();
    expect(reports, isNotEmpty);
    for (final report in reports) {
      expect(report.type, isNot(contains('candidate')));
      expect(report.values['packetsSent'] ?? 0, 0);
      expect(report.values['bytesSent'] ?? 0, 0);
    }
    await recording.stop();
  });

  testWidgets('no program records once a call is over, or never began', (
    tester,
  ) async {
    await addTwoMicrophones();
    await chooseForSystem('Null9TestSecond');
    Future<void> isClosed(String when) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await microphonesInUse(), isEmpty, reason: when);
    }

    final microphone = await GatedMicrophone.open(() => false);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await microphonesInUse(), {'Null9TestSecond'});
    await microphone.stop();
    await isClosed('after one that was never sent');
    for (final wait in [0, 100, 1000]) {
      a = LiveKitCallService();
      await a.join(_access(0));
      await Future<void>.delayed(Duration(milliseconds: wait));
      await a.leave();
      await isClosed('$wait ms after joining');
    }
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
      // A virtual microphone can pause by itself here. The README says how to avoid that.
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

  testWidgets('changing the noise suppression keeps the chosen microphone', (
    tester,
  ) async {
    final [first, second] = await addTwoMicrophones();
    final cleaner = _FakeCleaner();
    a = LiveKitCallService(cleaner: cleaner);
    await a.join(_access(0));
    Future<void> expectInUse(AudioDevice device, String when) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      // The remapped ones record from the machine's own, which is not in this list.
      expect(await microphonesInUse(), {device.name}, reason: when);
    }

    await a.useMicrophone(first);
    await expectInUse(first, 'after choosing the first');
    await a.useMicrophone(second);
    await expectInUse(second, 'after choosing the second');
    for (final choice in [
      NoiseSuppression.builtIn,
      NoiseSuppression.off,
      NoiseSuppression.strong,
    ]) {
      await a.setNoiseSuppression(choice);
      await expectInUse(second, 'after $choice');
    }
    cleaner.status = CleanerStatus.tooSlow;
    await _until('the built-in one runs', () => a.builtInNoiseRemoval);
    await expectInUse(second, 'on a device that is too slow');

    final changing = a.setNoiseSuppression(NoiseSuppression.off);
    await a.useMicrophone(first);
    await changing;
    await expectInUse(first, 'after choosing it during a change');
  });

  testWidgets('a choice made while joining counts', (tester) async {
    final slow = _SlowMicrophone();
    a = LiveKitCallService(openMicrophone: slow.open, cleaner: _FakeCleaner());
    final joining = a.join(_access(0));
    await slow.isAsked.future;
    expect(a.noiseRemoval.cleaner.status, CleanerStatus.cleaning);
    await a.setNoiseSuppression(NoiseSuppression.builtIn);
    expect(a.noiseRemoval.cleaner.status, CleanerStatus.off);
    slow.mayOpen.complete();
    await joining;
    expect(a.state.value.phase, CallPhase.inCall);
    await _until('the built-in one runs', () => a.builtInNoiseRemoval);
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

  testWidgets('deafens, sets a volume and measures the connection', (
    tester,
  ) async {
    await bothJoin();
    await a.setVolume(a.other!, 0.5);
    expect(a.other!.volume, 0.5);
    await a.setDeafened(true);
    expect(a.state.value.isDeafened, isTrue);
    await _until('others see a muted', () => b.other!.isMuted);
    await a.setDeafened(false);
    await _until('others see a unmuted', () => !b.other!.isMuted);
    await _until('both directions are measured', () {
      final now = a.connection.value;
      return now?.sent.lost != null &&
          now?.sent.jitter != null &&
          now?.received.lost != null;
    });
    final details = a.connection.value!;
    expect(details.ping, lessThan(const Duration(milliseconds: 100)));
    expect(details.sent.lost, lessThan(0.02));
    expect(details.received.lost, lessThan(0.02));
    expect(details.received.jitter, isNotNull);
    expect(details.received.kbps, inInclusiveRange(20, 600));
    expect(details.codec, 'opus');
    await a.leave();
    expect(a.connection.value, isNull);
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
      _saying('did not let you'),
    );
    expect(a.state.value.phase, CallPhase.idle);
    await a.join(_access(0));
    expect(a.state.value.phase, CallPhase.inCall);
  });

  testWidgets('says why it could not join', (tester) async {
    // As a web proxy whose media server is down.
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    proxy.listen((request) {
      request.response.statusCode = HttpStatus.badGateway;
      request.response.close();
    });
    final access = CallAccess.parse(
      server: 'ws://127.0.0.1:${proxy.port}',
      token: _tokens[0],
      testKey: 'integration test key',
    );
    await expectLater(a.join(access), _saying('not running'));
    await proxy.close(force: true);
    await expectLater(a.join(access), _saying('Could not reach'));
    expect(a.state.value.phase, CallPhase.idle);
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

  group('without a microphone,', () {
    late _FakeAccess access;
    setUp(() {
      access = _FakeAccess();
      a = LiveKitCallService(microphoneAccess: access);
    });

    /// b hears a once a unmutes, and not before.
    Future<void> unmute() async {
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.isMicrophoneOpen, isFalse);
      expect(b.other!.isMuted, isTrue);
      await a.setMuted(false);
      await _until(
        'b hears a',
        () => !b.other!.isMuted && b.other!.isEncrypted && b.other!.isTalking,
      );
    }

    for (final problem in MicrophoneProblem.values) {
      testWidgets('someone can listen: ${problem.name}', (tester) async {
        access.problem = problem;
        await a.join(_access(0));
        await b.join(_access(1));
        expect(a.state.value.phase, CallPhase.inCall);
        expect(a.state.value.microphoneProblem, problem);
        await _until(
          'a hears b',
          () => (a.other?.isEncrypted ?? false) && a.other!.isTalking,
        );
        expect(a.room!.localParticipant!.trackPublications, isEmpty);
        await expectLater(
          a.setMuted(false),
          throwsA(
            isA<CallException>().having(
              (error) => error.message,
              'message',
              problem.message,
            ),
          ),
        );
        expect(a.state.value.isMuted, isTrue);

        access.problem = null;
        await _until(
          'a notices',
          () => a.state.value.microphoneProblem == null,
        );
        await unmute();
      });
    }

    testWidgets('someone is asked again, or sent to the settings', (
      tester,
    ) async {
      access.problem = MicrophoneProblem.refused;
      await a.join(_access(0));
      await b.join(_access(1));
      await _until('b sees a', () => b.other != null);
      final asked = access.askCount;
      access.onAsk = MicrophoneProblem.blocked;
      await a.fixMicrophone();
      expect(access.askCount, asked + 1);
      expect(a.state.value.microphoneProblem, MicrophoneProblem.blocked);
      await a.fixMicrophone();
      expect(access.askCount, asked + 1);
      expect(access.settingsCount, 1);
      access.canOpenSettings = false;
      await expectLater(a.fixMicrophone(), throwsA(isA<CallException>()));
      access.problem = null;
      await _until('a notices', () => a.state.value.microphoneProblem == null);
      await unmute();
    });

    testWidgets('taken away during the call: nothing is sent', (tester) async {
      await bothJoin();
      access.problem = MicrophoneProblem.blocked;
      await _until(
        'a notices',
        () => a.state.value.microphoneProblem == MicrophoneProblem.blocked,
      );
      expect(a.state.value.isMuted, isTrue);
      await _until(
        'the microphone is gone',
        () => a.room!.localParticipant!.trackPublications.isEmpty,
      );
      access.problem = null;
      await _until('a notices', () => a.state.value.microphoneProblem == null);
      await _until('b sees a muted', () => b.other!.isMuted);
      await unmute();
    });

    testWidgets('leaving while the system asks opens nothing', (tester) async {
      access.holdAsk = Completer();
      final joining = a.join(_access(0));
      await _until('the system asks', () => access.askCount == 1);
      await a.leave();
      access.holdAsk!.complete();
      await joining;
      expect(a.state.value.phase, CallPhase.idle);
      expect(a.room, isNull);
    });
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

  for (final (what, end) in [
    ('leaving', (LiveKitCallService call) => call.leave()),
    (
      'encryption that fails',
      (LiveKitCallService call) async => call.encryption!.onSendingFailed!(),
    ),
  ]) {
    testWidgets('a new call outlasts the slow end of the last: $what', (
      tester,
    ) async {
      final mayStop = Completer<void>();
      addTearDown(() => mayStop.isCompleted ? null : mayStop.complete());
      late final GatedMicrophone slow;
      var opened = 0;
      final call = LiveKitCallService(
        openMicrophone: (isAllowed, {builtInNoiseRemoval = true}) async {
          final microphone = await GatedMicrophone.open(isAllowed);
          if (opened++ > 0) return microphone;
          return slow = _SlowToStop(microphone, isAllowed, mayStop.future);
        },
      );
      addTearDown(call.leave);
      await call.join(_access(0));
      final oldRoom = call.room!;
      final oldEncryption = call.encryption!;
      await _until('it is sending', () => slow.mediaStreamTrack.enabled);
      final ending = end(call);
      await _until('it is ending', () => call.room == null);
      // Even if it never finishes stopping.
      expect(slow.mediaStreamTrack.enabled, isFalse);
      await call.leave();
      await call.join(_access(0));
      expect(call.state.value.phase, CallPhase.inCall);
      final phases = <CallPhase>{};
      call.state.addListener(() => phases.add(call.state.value.phase));
      // The last call can still report things while it ends.
      oldEncryption.onSendingFailed?.call();
      oldRoom.events
        ..emit(const RoomReconnectingEvent())
        ..emit(RoomDisconnectedEvent(reason: DisconnectReason.roomDeleted));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      mayStop.complete();
      await ending;
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(call.state.value.phase, CallPhase.inCall);
      expect(phases.difference({CallPhase.inCall}), isEmpty);
    });
  }

  for (final (what, end) in [
    ('never stops', () => Completer<void>().future),
    ('fails to stop', () => Future<void>.error(StateError('stuck'))..ignore()),
  ]) {
    testWidgets(
      'a microphone that $what: nothing is sent or heard, and the call ends',
      (tester) async {
        late final GatedMicrophone stuck;
        a = LiveKitCallService(
          openMicrophone: (isAllowed, {builtInNoiseRemoval = true}) async =>
              stuck = _SlowToStop(
                await GatedMicrophone.open(isAllowed),
                isAllowed,
                end(),
              ),
        );
        await bothJoin();
        final heard = a
            .room!
            .remoteParticipants
            .values
            .single
            .audioTrackPublications
            .single
            .track!;
        expect(stuck.mediaStreamTrack.enabled, isTrue);
        expect(heard.mediaStreamTrack.enabled, isTrue);
        final leaving = a.leave();
        expect(stuck.mediaStreamTrack.enabled, isFalse);
        // The connection is still open.
        expect(heard.mediaStreamTrack.enabled, isFalse);
        await leaving.timeout(const Duration(seconds: 15));
        expect(a.state.value.phase, CallPhase.idle);
        expect(stuck.mediaStreamTrack.enabled, isFalse);
        expect(heard.mediaStreamTrack.enabled, isFalse);
        await _until('b is alone', () => b.other == null);
      },
    );
  }

  testWidgets('lists and picks microphones and speakers', (tester) async {
    await bothJoin();
    final microphones = await a.microphones();
    final speakers = await a.speakers();
    expect(microphones, isNotEmpty);
    expect(speakers, isNotEmpty);
    await a.useMicrophone(microphones.last);
    await a.useSpeaker(speakers.last);
  });

  testWidgets('sound that only claims to be encrypted is never played', (
    tester,
  ) async {
    Future<void> expectSilence(String when) async {
      await _until('a sees them', () => a.other != null);
      // The first report can take a while.
      Map<dynamic, dynamic> voice = {};
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while ((voice['packetsReceived'] as num? ?? 0) <= 50) {
        if (DateTime.now().isAfter(deadline)) {
          fail('The microphone hears nothing');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        voice = (await a.incomingVoice()).singleOrNull ?? {};
      }
      expect(voice['totalAudioEnergy'], 0, reason: when);
      expect(a.other!.isEncrypted, isFalse);
    }

    // Any sound at the start is short, so look more than once.
    final liar = await _joinWithoutEncrypting(_tokens[1]);
    for (var i = 0; i < 4; i++) {
      await a.join(_access(0));
      await expectSilence('they were there first');
      if (i < 3) await a.leave();
    }
    await a.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'a is reconnecting',
      () => a.state.value.phase == CallPhase.reconnecting,
    );
    await _until('a is back', () => a.state.value.phase == CallPhase.inCall);
    await expectSilence('a came back');
    await liar.disconnect();
    await liar.dispose();
    await _until('they are gone', () => a.other == null);
    final again = await _joinWithoutEncrypting(_tokens[1]);
    addTearDown(again.dispose);
    addTearDown(again.disconnect);
    await expectSilence('they came later');
  });

  testWidgets('sound stays silent whatever number it arrives under', (
    tester,
  ) async {
    await a.join(_access(0));
    var changed = 0;
    a.changeOffers(
      (sdp) => sdp.replaceAllMapped(RegExp(r'a=ssrc:(\d+)'), (match) {
        changed++;
        return 'a=ssrc:${int.parse(match[1]!) ^ 12345}';
      }),
    );
    final liar = await _joinWithoutEncrypting(_tokens[1]);
    addTearDown(liar.dispose);
    addTearDown(liar.disconnect);
    await _until('a sees them', () => a.other != null);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(changed, greaterThan(0));
    expect(await a.allEnergy(), 0);
    expect(a.other!.isEncrypted, isFalse);
    // Opening the track lets in only what the server announced and we decrypt.
    final track = a
        .room!
        .remoteParticipants
        .values
        .single
        .audioTrackPublications
        .single
        .track!
        .mediaStreamTrack;
    (track as IncomingTrack).isOpen = true;
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await a.allEnergy(), 0);
  });

  for (final (what, name) in [
    ('one name for two tracks', (String _) => 'TR_same'),
    ('the name of our own microphone', (String own) => own),
  ]) {
    testWidgets('tells tracks apart when the server uses $what', (
      tester,
    ) async {
      await a.join(_access(0));
      final own = a.ownMicrophone;
      a.changeOffers(
        (sdp) => sdp.replaceAllMapped(
          RegExp(r'^(a=msid:\S+) \S+', multiLine: true),
          (match) => '${match[1]} ${name(own)}',
        ),
      );
      await b.join(_access(1));
      final sources = await b.shareSources();
      await b.startShare(
        sources.firstWhere((source) => source.kind == ShareKind.screen),
        frameRate: 30,
      );
      await _until(
        'a sees the share',
        () => a.state.value.shares.any((share) => share.isEncrypted),
      );
      final names = [
        for (final publication
            in a
                .room!
                .remoteParticipants
                .values
                .single
                .trackPublications
                .values)
          publication.track!.mediaStreamTrack.id,
      ];
      expect({...names, own}, hasLength(3));
    });
  }

  testWidgets('agrees on nothing when something can not be encrypted', (
    tester,
  ) async {
    final us = await CallConnections(
      decrypt: (_) async {},
      encrypt: (_, _) async => throw StateError('refused'),
    ).connect({});
    addTearDown(us.close);
    final microphone = await GatedMicrophone.open(() => false);
    addTearDown(microphone.stop);
    final track = microphone.mediaStreamTrack;
    await expectLater(us.addTransceiver(track: track), throwsStateError);
    await expectLater(us.createOffer(), throwsStateError);
  });

  testWidgets('an offer waits for the encryption of what is being added', (
    tester,
  ) async {
    final attached = Completer<void>();
    final us = await CallConnections(
      decrypt: (_) async {},
      encrypt: (_, _) => attached.future,
    ).connect({});
    addTearDown(us.close);
    final microphone = await GatedMicrophone.open(() => false);
    addTearDown(microphone.stop);
    final adding = us.addTransceiver(track: microphone.mediaStreamTrack);
    var isOffered = false;
    final offering = us.createOffer().whenComplete(() => isOffered = true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(isOffered, isFalse);
    attached.complete();
    await adding;
    expect((await offering).sdp, contains('m=audio'));
  });

  testWidgets('nothing is added while an offer is being made', (tester) async {
    final us = await CallConnections(
      decrypt: (_) async {},
      encrypt: (_, _) async {},
    ).connect({});
    addTearDown(us.close);
    final microphone = await GatedMicrophone.open(() => false);
    addTearDown(microphone.stop);
    final done = <String>[];
    final offering = us.createOffer().then((offer) {
      done.add('offer');
      return offer;
    });
    final adding = us
        .addTransceiver(track: microphone.mediaStreamTrack)
        .then((_) => done.add('microphone'));
    expect((await offering).sdp, isNot(contains('m=audio')));
    await adding;
    expect(done, ['offer', 'microphone']);
  });

  testWidgets('decrypts a new receiver that takes the place of an old one', (
    tester,
  ) async {
    var decrypted = 0;
    final connections = CallConnections(
      decrypt: (_) async => decrypted++,
      encrypt: (_, _) async {},
    );
    final them = await rtc.createPeerConnection({});
    final us = await connections.connect({});
    addTearDown(them.close);
    addTearDown(us.close);
    Future<void> agree() async {
      await them.setLocalDescription(await them.createOffer({}));
      final offer = (await them.getLocalDescription())!;
      await us.setRemoteDescription(offer);
      final answer = await us.createAnswer();
      await us.setLocalDescription(answer);
      await them.setRemoteDescription(answer);
    }

    Future<rtc.RTCRtpTransceiver> add() => them.addTransceiver(
      kind: rtc.RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: rtc.RTCRtpTransceiverInit(
        direction: rtc.TransceiverDirection.SendOnly,
        streams: [],
      ),
    );
    final first = await add();
    await agree();
    await agree();
    expect(decrypted, 1);
    await first.stop();
    await agree();
    await add();
    await agree();
    expect(decrypted, 2);
  });

  testWidgets('checks belong to one track, not to its name', (tester) async {
    await bothJoin();
    final mine = a.room!.localParticipant!.audioTrackPublications.single;
    expect(a.encryption!.isWorkingOn(mine), isTrue);
    final namesake = RemoteTrackPublication(
      participant: a.room!.remoteParticipants.values.single,
      // ignore: invalid_use_of_internal_member
      info: mine.latestInfo!,
      track: null,
    );
    expect(a.encryption!.isWorkingOn(namesake), isFalse);
  });

  testWidgets('hears and sees people again who come back', (tester) async {
    await a.join(_access(0));
    for (var i = 0; i < 3; i++) {
      await b.join(_access(1));
      await _until('a hears b', () => a.other?.isEncrypted ?? false);
      final source = (await b.shareSources()).firstWhere(
        (source) => source.kind == ShareKind.screen,
      );
      for (var j = 0; j < 2; j++) {
        await b.startShare(source, frameRate: 30);
        await _until(
          'a sees share $j of visit $i',
          () => a.state.value.shares.any((share) => share.isEncrypted),
        );
        await b.stopShare();
        await _until('the share ends', () => a.state.value.shares.isEmpty);
      }
      await b.leave();
      await _until('b is gone', () => a.other == null);
    }
  });

  testWidgets('hears someone again after not receiving them for a while', (
    tester,
  ) async {
    await bothJoin();
    final voice =
        a.room!.remoteParticipants.values.single.audioTrackPublications.single;
    for (var i = 0; i < 2; i++) {
      await voice.unsubscribe();
      await _until('it stops', () => !a.other!.isEncrypted);
      await voice.subscribe();
      await _until('it is back', () => a.other!.isEncrypted);
    }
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

  /// How high the picture is that b receives.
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

  testWidgets('a limit set during a share makes it smaller', (tester) async {
    await bothJoin();
    final sources = await a.shareSources();
    await a.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
    );
    await untilHeight((height) => height > 720);
    await a.limitShare(const ShareLimits(maxHeight: 720, maxKbps: 2000));
    await untilHeight((height) => height > 0 && height <= 720);
    await a.limitShare(const ShareLimits());
    await untilHeight((height) => height > 720);
  });

  testWidgets('a share has the height that the person chose', (tester) async {
    await bothJoin();
    final sources = await a.shareSources();
    await a.startShare(
      sources.firstWhere((source) => source.kind == ShareKind.screen),
      frameRate: 30,
      height: 540,
    );
    await untilHeight((height) => height == 540);
    // A server that allows more does not change what the person chose.
    await a.limitShare(const ShareLimits(maxHeight: 720));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(await receivedHeight(), 540);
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

  group('a moderator', skip: _admin.isEmpty, () {
    testWidgets('mutes someone, who can unmute once it ends', (tester) async {
      await bothJoin();
      await _until('b hears a', () => b.other!.isTalking);
      await _allow(a, ['SCREEN_SHARE']);
      await _until('a knows', () => !a.state.value.maySpeak);
      expect(a.state.value.isMuted, isTrue);
      await _until('b sees a muted', () => b.other!.isMuted);
      expect(a.room!.localParticipant!.audioTrackPublications, isEmpty);
      await expectLater(a.setMuted(false), throwsA(isA<CallException>()));
      // Undoing this must not unmute either.
      await a.setDeafened(true);
      await a.setDeafened(false);
      expect(a.state.value.isMuted, isTrue);

      await _allow(a, ['MICROPHONE', 'SCREEN_SHARE']);
      await _until('a may speak', () => a.state.value.maySpeak);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(a.state.value.isMuted, isTrue);
      expect(a.room!.localParticipant!.audioTrackPublications, isEmpty);
      expect(b.other!.isTalking, isFalse);

      await a.setMuted(false);
      await _until(
        'b hears a again',
        () => b.other!.isTalking && b.other!.isEncrypted && a.me!.isEncrypted,
      );
      await a.setMuted(true);
      await _until('b sees a muted', () => b.other!.isMuted);
    });

    testWidgets('does not change which microphone someone uses', (
      tester,
    ) async {
      final [_, second] = await addTwoMicrophones();
      // Two people in one app would keep the same device open.
      a = LiveKitCallService(cleaner: _FakeCleaner());
      await a.join(_access(0));
      await a.useMicrophone(second);
      await _allow(a, ['SCREEN_SHARE']);
      await _until('a knows', () => !a.state.value.maySpeak);
      await _allow(a, ['MICROPHONE', 'SCREEN_SHARE']);
      await _until('a may speak', () => a.state.value.maySpeak);
      await a.setMuted(false);
      await _until('a is heard', () => a.me!.isEncrypted);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await microphonesInUse(), {second.name});
      await a.setNoiseSuppression(NoiseSuppression.off);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await microphonesInUse(), {second.name});
    });

    testWidgets('closes a microphone that is changing its noise suppression', (
      tester,
    ) async {
      final [_, second] = await addTwoMicrophones();
      a = LiveKitCallService(cleaner: _FakeCleaner());
      await a.join(_access(0));
      await a.useMicrophone(second);
      for (final choice in [NoiseSuppression.off, NoiseSuppression.builtIn]) {
        await _allow(a, ['SCREEN_SHARE']);
        final changing = a.setNoiseSuppression(choice);
        await _until('a knows', () => !a.state.value.maySpeak);
        await changing;
        // A busy machine can take a while to let go of it.
        for (var i = 0; i < 100 && (await microphonesInUse()).isNotEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        // It must stay closed too.
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(await microphonesInUse(), isEmpty);
        await _allow(a, ['MICROPHONE', 'SCREEN_SHARE']);
        await _until('a may speak', () => a.state.value.maySpeak);
        await a.setMuted(false);
        await _until('a is heard', () => a.me!.isEncrypted);
        await _until(
          'the choice holds',
          () => a.builtInNoiseRemoval == (choice == NoiseSuppression.builtIn),
        );
      }
    });
  });

  testWidgets('only the microphone that the app mutes can carry sound', (
    tester,
  ) async {
    await bothJoin();
    await a.setMuted(true);
    final other = await GatedMicrophone.open(() => false);
    addTearDown(other.stop);
    await a.room!.localParticipant!.publishAudioTrack(other);
    for (var i = 0; i < 15; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // ignore: invalid_use_of_internal_member
      a.room!.events.emit(const RoomReconnectedEvent());
      expect(other.mediaStreamTrack.enabled, isFalse);
    }
    expect(a.state.value.isMuted, isTrue);
  });

  testWidgets('unmuting never opens a second microphone while joining', (
    tester,
  ) async {
    final slow = _SlowMicrophone();
    a = LiveKitCallService(openMicrophone: slow.open);
    final joining = a.join(_access(0), isMuted: true);
    await slow.isAsked.future;
    // The connection dropped for a moment, so the app shows the call's buttons.
    // ignore: invalid_use_of_internal_member
    a.room!.events.emit(const RoomReconnectedEvent());
    await _until('it is back', () => a.state.value.phase == CallPhase.inCall);
    // Opening a second one would complete isAsked again, which throws.
    await a.setMuted(false);
    expect(a.state.value.isMuted, isFalse);
    slow.mayOpen.complete();
    await joining;
    expect(a.state.value.isMuted, isFalse);
    expect(a.room!.localParticipant!.audioTrackPublications, hasLength(1));
    await _until('a is heard', () => a.me!.isEncrypted);
  });

  testWidgets('muting and deafening while joining count', (tester) async {
    await b.join(_access(1));
    // Before there is a connection, and once the microphone opens.
    for (final isEarly in [true, false]) {
      final slow = _SlowMicrophone();
      a = LiveKitCallService(openMicrophone: slow.open);
      final joining = a.join(_access(0));
      if (!isEarly) await slow.isAsked.future;
      await a.setDeafened(true);
      expect(a.state.value.isDeafened, isTrue);
      expect(a.state.value.isMuted, isTrue);
      expect(a.state.value.phase, CallPhase.joining);
      slow.mayOpen.complete();
      await joining;
      expect(a.state.value.isDeafened, isTrue);
      expect(a.microphone!.mediaStreamTrack.enabled, isFalse);
      await a.setDeafened(false);
      await _until('a is heard', () => b.other?.isEncrypted ?? false);
      await a.leave();
      await _until('b sees a gone', () => b.other == null);
    }
  });

  testWidgets('a mute that ends while the microphone opens still counts', (
    tester,
  ) async {
    final slow = _SlowMicrophone();
    a = LiveKitCallService(openMicrophone: slow.open);
    final joining = a.join(_access(0));
    await slow.isAsked.future;
    await _allow(a, ['SCREEN_SHARE']);
    await _until('a knows', () => !a.state.value.maySpeak);
    await _allow(a, ['MICROPHONE', 'SCREEN_SHARE']);
    await _until('a may speak', () => a.state.value.maySpeak);
    slow.mayOpen.complete();
    await joining;
    expect(a.state.value.isMuted, isTrue);
    expect(a.microphone!.mediaStreamTrack.enabled, isFalse);
  }, skip: _admin.isEmpty);

  testWidgets('someone who joins deafened hears nothing until they undeafen', (
    tester,
  ) async {
    await b.join(_access(1));
    await a.join(_access(0), isMuted: true, isDeafened: true);
    expect(a.state.value.isDeafened, isTrue);
    await _until('a gets the sound of b', () => a.other?.isEncrypted ?? false);
    bool isPlaying() => a
        .room!
        .remoteParticipants
        .values
        .single
        .audioTrackPublications
        .single
        .track!
        .mediaStreamTrack
        .enabled;
    expect(isPlaying(), isFalse);
    await a.setDeafened(false);
    expect(isPlaying(), isTrue);
    expect(a.state.value.isMuted, isTrue);
  });

  testWidgets('someone who joins muted is silent until they unmute', (
    tester,
  ) async {
    await b.join(_access(1));
    await a.join(_access(0), isMuted: true);
    expect(a.state.value.isMuted, isTrue);
    await _until('b sees a muted', () => b.other?.isMuted ?? false);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(b.other!.isTalking, isFalse);
    await a.setMuted(false);
    await _until(
      'b hears a, encrypted',
      () => b.other!.isTalking && b.other!.isEncrypted,
    );
  });
}
