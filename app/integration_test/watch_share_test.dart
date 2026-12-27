// Watching shares with real pictures: a real Null9 server, a real media server, and the
// app from its session down. The README says how to run it. The numbers in the names are
// those of "How it is tested" in docs/watch-keys.md.
// ignore_for_file: implementation_imports
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show RemoteTrack, RemoteTrackPublication, Room, TrackSource, TrackType;
import 'package:livekit_client/src/audio/audio_frame_capture.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_connection.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/watching_shares.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'test_server.dart';
import 'two_microphones.dart';

Future<void> _until(
  String what,
  bool Function() isTrue, [
  String Function()? seen,
]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting until $what. ${seen?.call() ?? ''}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Something that the media library counts about a track that arrives.
Future<num> _count(RemoteTrack? track, String name) async {
  final reports = await track?.receiver?.getStats() ?? const [];
  return reports
              .where((report) => report.type == 'inbound-rtp')
              .firstOrNull
              ?.values[name]
          as num? ??
      0;
}

/// Subscribes to everything of one kind in a room, as a changed app could, and gives the
/// first such track.
Future<RemoteTrack> _force(Room room, TrackType kind) async {
  Iterable<RemoteTrackPublication> all() => room.remoteParticipants.values
      .expand((person) => person.trackPublications.values)
      .where((one) => one.kind == kind);
  await _until('there is one', () => all().isNotEmpty);
  await all().first.subscribe();
  await _until('it arrives', () => all().first.track != null);
  return all().first.track!;
}

Future<void> _untilMoreThan(RemoteTrack track, String what, num before) async {
  for (var i = 0; i < 100; i++) {
    if (await _count(track, what) > before) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('$what stays at ${await _count(track, what)}');
}

/// Plays one tone on the left and one on the right until the test ends, from another
/// program or from one that belongs to Null9.
Future<void> _play(
  String speaker, {
  required int left,
  required int right,
  required bool isOwn,
}) async {
  const rate = 48000;
  // Every tone here fits 0.1 seconds.
  final sound = Int16List(rate ~/ 10 * 2);
  for (var i = 0; i < rate ~/ 10; i++) {
    sound[2 * i] = (6000 * sin(2 * pi * left * i / rate)).round();
    sound[2 * i + 1] = (6000 * sin(2 * pi * right * i / rate)).round();
  }
  final player = await Process.start(
    'pacat',
    [
      '--device=$speaker',
      '--rate=$rate',
      '--channels=2',
      '--format=s16le',
      '--latency-msec=50',
    ],
    mode: isOwn ? ProcessStartMode.normal : ProcessStartMode.detachedWithStdio,
  );
  player.stdin.done.ignore();
  var isPlaying = true;
  unawaited(() async {
    try {
      while (isPlaying) {
        player.stdin.add(sound.buffer.asUint8List());
        await player.stdin.flush();
      }
    } on Exception {
      // It was stopped.
    }
  }());
  addTearDown(() {
    isPlaying = false;
    player.kill();
  });
}

/// How loud some tones are on each side of what arrives on a track in one second.
Future<Map<int, (double, double)>> _tonesOf(RemoteTrack track) async {
  final capture = createAudioFrameCapture();
  final sound = <int>[];
  var channels = 0;
  final listening = capture.frameStream.listen((piece) {
    channels = piece.channels;
    final data = Uint8List.fromList(piece.data);
    sound.addAll(data.buffer.asInt16List(0, data.length ~/ 2));
  });
  final isStarted = await capture.start(
    track: track.mediaStreamTrack,
    rendererId: 'test${DateTime.now().microsecondsSinceEpoch}',
    sampleRate: 48000,
    channels: 2,
    format: AudioFormat.Int16,
  );
  expect(isStarted, isTrue);
  await _until('there is a second', () => sound.length >= 96000);
  // A voice has one, whatever was asked for.
  expect(channels, inInclusiveRange(1, 2));
  await capture.stop();
  await listening.cancel();
  double loudness(int hertz, int side) {
    var (real, other) = (0.0, 0.0);
    for (var i = 0; i < 48000; i++) {
      final turn = 2 * pi * hertz * i / 48000;
      real += sound[channels * i + side % channels] * cos(turn);
      other += sound[channels * i + side % channels] * sin(turn);
    }
    return sqrt(real * real + other * other) / 24000;
  }

  return {
    for (final hertz in [440, 1000, 1500])
      hertz: (loudness(hertz, 0), loudness(hertz, 1)),
  };
}

/// The share part with a made-up picture. Its README says how to build it.
final _sharePart = Platform.environment['NULL9_SHARE_PART'];

/// The connection to the Null9 server, which can lie and break.
class _Socket implements LiveSocket {
  _Socket(this._real) {
    _real.messages.listen(_messages.add, onDone: _messages.close);
  }

  final LiveSocket _real;
  final _messages = StreamController<String>();

  /// Acts as if the server had sent [message].
  void pretend(Map<String, Object?> message) =>
      _messages.add(jsonEncode(message));

  @override
  Stream<String> get messages => _messages.stream;
  @override
  int? get closeCode => _real.closeCode;
  @override
  void send(String message) => _real.send(message);
  @override
  void close() => _real.close();
}

/// One person with the whole app but its screens.
class _Person {
  _Person(this.session, this.service);

  _Socket? socket;

  /// While this is false, there is no Null9 server for this person.
  bool hasServer = true;

  final Session session;
  final LiveKitCallService service;

  String get id => session.account.id;
  WatchingShares get watching => service.watching;
  OwnShareState? get own => watching.state.value.own;
  WatchedShare get watched => watching.state.value.watched.single;

  Future<void> join(String channel) => session.joinCall(
    session.server!.channels.firstWhere((one) => one.id == channel),
  );

  /// The sound that comes from the one other person in the room.
  RemoteTrack? soundOf(Room? room, {required bool isShare}) => room
      ?.remoteParticipants
      .values
      .expand((person) => person.audioTrackPublications)
      .where((one) => one.name.startsWith('watch-sound:') == isShare)
      .firstOrNull
      ?.track;

  Future<void> share({int? maxKbps, bool withSound = false}) async {
    final source = (await service.shareSources()).first;
    await service.startShare(
      source,
      frameRate: 30,
      maxKbps: maxKbps,
      withSound: withSound,
    );
    await _until(
      'the share is sent',
      () => service.state.value.shares.any((one) => one.isEncrypted),
      () => '${service.state.value.shareNotice}',
    );
  }

  Future<void> watch(_Person sharer, String channel) async {
    // The server tells everyone about the share a moment after it starts.
    await _until(
      'there is something to watch',
      () =>
          session.callers(channel)[sharer.id]?.watchGroups.isNotEmpty ?? false,
    );
    watching.watch(channel, sharer.id);
    await sees(sharer);
  }

  Future<void> sees(_Person sharer) async {
    await _until('there is a picture', () => watched.hasPicture, _describe);
    await expectPictures();
  }

  String _describe() => watching.state.value.watched
      .map((one) => '${one.phase} ${one.end} ${one.hasPicture}')
      .join(', ');

  /// How many pictures of the share this person has decoded.
  Future<num> pictures() => incoming('framesDecoded');

  Future<num> incoming(String name) =>
      _count(watching.trackOf(watched) as RemoteTrack?, name);

  /// Waits until this person sees something new.
  Future<void> expectPictures() async {
    var before = await pictures();
    for (var i = 0; i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final now = await pictures();
      if (now < before) before = now; // It comes over another connection now.
      if (now > before + 5) return;
    }
    fail('Nothing new arrives. ${_describe()}');
  }

  Set<String> get viewersOfOwn => {
    for (final one in own?.viewers ?? const <ShareDevice>[]) one.userId,
  };
  Set<String> get viewersOfWatched => {
    for (final one in watched.viewers) one.userId,
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
  });
  tearDown(() async {
    for (final person in people) {
      await person.service.leave();
      person.session.dispose();
    }
  });

  Future<_Person> person({bool withSharePart = false}) async {
    final made = await call.person();
    // Only the app's own connection may speak for them.
    await made.disconnect();
    final service = withSharePart
        ? LiveKitCallService(
            sharePart: _sharePart,
            shareSupport: const ShareSupport(
              screens: true,
              windows: true,
              desktopAsks: true,
              desktopOffers: true,
            ),
          )
        : LiveKitCallService();
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = made.token;
    late final _Person person;
    final session = Session(
      knownDevices: KnownDevices(null),
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () async {
        if (!person.hasServer) throw const SocketException('No server');
        return person.socket = _Socket(await connectLive(address, made.token));
      },
      voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
      onEnded: (end) => fail('$end'),
    );
    person = _Person(session, service);
    people.add(person);
    session.start();
    await _until(
      'the app is connected',
      () => session.liveStatus.value.isConnected && session.server != null,
    );
    return person;
  }

  Future<_Person> inCall({
    bool withSharePart = false,
    NoiseSuppression? noise,
  }) async {
    final one = await person(withSharePart: withSharePart);
    if (noise != null) await one.service.setNoiseSuppression(noise);
    await one.join(call.channel);
    await _until(
      'they are in the call',
      () => one.service.state.value.isPrivate,
      () => '${one.service.state.value.notice} ${one.session.callNotice}',
    );
    return one;
  }

  for (final withSharePart in [false, true]) {
    group(
      withSharePart ? 'from the share part,' : 'from the app,',
      () {
        testWidgets('people in the call and outside it see a share', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final inside = await inCall();
          final outside = await person();
          await sharer.share();
          await inside.watch(sharer, call.channel);
          await outside.watch(sharer, call.channel);

          final everyone = {inside.id, outside.id};
          await _until(
            'all have the same list',
            () =>
                [
                  sharer.viewersOfOwn,
                  inside.viewersOfWatched,
                  outside.viewersOfWatched,
                ].every(
                  (one) =>
                      '${one.toList()..sort()}' ==
                      '${everyone.toList()..sort()}',
                ),
          );
          // They watch, but are not in the call.
          expect(outside.service.state.value.phase, CallPhase.idle);
          for (final one in [sharer, inside]) {
            expect(one.service.state.value.people, hasLength(2));
          }
          final shown = {
            for (final one in sharer.own!.viewers) one.userId: one.isInCall,
          };
          expect(shown, {inside.id: true, outside.id: false});

          // Taking someone out does not touch the others.
          sharer.watching.takeOut(outside.id);
          await _until(
            'they are out',
            () => outside.watched.end == WatchEnd.takenOut,
            outside._describe,
          );
          expect(outside.watched.hasPicture, isFalse);
          await _until(
            'the list says so',
            () => sharer.viewersOfOwn.length == 1,
          );
          await inside.expectPictures();
          expect(inside.service.state.value.people, hasLength(2));

          await sharer.service.stopShare();
          await _until(
            'it is over',
            () => inside.watched.end == WatchEnd.over,
            inside._describe,
          );
          expect(sharer.own, isNull);
        });

        testWidgets('a viewer comes into the call and leaves it again', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final viewer = await person();
          await sharer.share();
          await viewer.watch(sharer, call.channel);
          await viewer.join(call.channel);
          await _until(
            'they are in the call',
            () => viewer.service.state.value.isPrivate,
          );
          await viewer.sees(sharer);
          await _until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => one.isInCall),
          );
          await viewer.session.leaveCall();
          await _until(
            'they are out of the call',
            () => viewer.service.state.value.phase == CallPhase.idle,
          );
          await viewer.sees(sharer);
          await _until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => !one.isInCall),
          );
        });
      },
      skip: withSharePart && _sharePart == null
          ? 'NULL9_SHARE_PART is not set.'
          : false,
    );
  }

  testWidgets('1, 2. nobody can open what is not for them', (tester) async {
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share();
    await outside.watch(sharer, call.channel);

    // The app itself asks for nothing else.
    final alone =
        (outside.watching.connectionTo(call.channel)! as WatchConnection).room!;
    Iterable<RemoteTrackPublication> got(Room room, TrackType kind) => room
        .remoteParticipants
        .values
        .expand((person) => person.trackPublications.values)
        .where((one) => one.kind == kind && one.subscribed);
    expect(got(alone, TrackType.AUDIO), isEmpty);
    expect(got(inside.service.room!, TrackType.VIDEO), isEmpty);

    final voice = await _force(alone, TrackType.AUDIO);
    await _untilMoreThan(voice, 'packetsReceived', 200);
    expect(await _count(voice, 'totalAudioEnergy'), 0);
    final heard = got(inside.service.room!, TrackType.AUDIO).first.track!;
    await _untilMoreThan(heard, 'totalAudioEnergy', 0);

    final picture = await _force(inside.service.room!, TrackType.VIDEO);
    await _untilMoreThan(picture, 'packetsReceived', 100);
    expect(await _count(picture, 'framesDecoded'), 0);
    await outside.expectPictures();
  });

  // Nothing else may play on this machine meanwhile.
  for (final withSharePart in [false, true]) {
    testWidgets(
      'the sound of a share, ${withSharePart ? 'beside the share part' : 'from the app'}',
      (tester) async {
        await addMicrophoneInRoom('Null9TestVoice');
        await _play('Null9TestVoiceRoom', left: 440, right: 440, isOwn: true);
        await chooseForSystem('Null9TestVoice');
        // Or the microphone would hear what the others say.
        await addSpeaker('Null9TestSpeaker');
        await chooseSpeaker('Null9TestSpeaker');
        await addSpeaker('Null9TestGame');
        await _play('Null9TestGame', left: 1000, right: 1500, isOwn: false);
        // Anything else would take a steady tone for noise.
        const noise = NoiseSuppression.off;
        final sharer = await inCall(withSharePart: withSharePart, noise: noise);
        final inside = await inCall(noise: noise);
        final outside = await person();
        await sharer.share(withSound: true);
        await inside.watch(sharer, call.channel);
        await outside.watch(sharer, call.channel);
        for (final one in [inside, outside]) {
          await _until(
            'there is sound',
            () => one.watched.hasSound,
            () =>
                '${sharer.service.state.value.shareNotice} '
                '${sharer.service.room?.localParticipant?.trackPublications.values.map((one) => '${one.source} ${one.name} ${one.track?.mediaStreamTrack.enabled}')}',
          );
        }
        expect(sharer.service.state.value.shareNotice, isNull);
        await Future<void>.delayed(const Duration(seconds: 3));

        final alone =
            (outside.watching.connectionTo(call.channel)! as WatchConnection)
                .room;
        for (final room in [inside.service.room, alone]) {
          final tones = await _tonesOf(inside.soundOf(room, isShare: true)!);
          debugPrint('share: $tones');
          expect(tones[1000]!.$1, greaterThan(3000));
          expect(tones[1500]!.$2, greaterThan(3000));
          // It is in stereo.
          expect(tones[1000]!.$2, lessThan(100));
          expect(tones[1500]!.$1, lessThan(100));
          // Neither the microphone nor the call, which this app plays, is in it.
          expect(tones[440]!.$1, lessThan(5));
          expect(tones[440]!.$2, lessThan(5));
        }
        // All of them are in one app here. What it plays confuses its echo removal, so
        // it has to be quiet before the voice is worth looking at.
        await inside.service.setMuted(true);
        for (final one in [inside, outside]) {
          one.watching.setVolume(one.watched, 0);
        }
        await inside.service.setVolume(
          inside.service.state.value.people.firstWhere((one) => !one.isMe),
          0,
        );
        await Future<void>.delayed(const Duration(seconds: 3));
        final voice = await _tonesOf(
          inside.soundOf(inside.service.room, isShare: false)!,
        );
        debugPrint('voice: $voice');
        expect(voice[440]!.$1, greaterThan(1000));
        expect(voice[1000]!.$1, lessThan(5));

        await inside.service.setMuted(false);
        await _until(
          'everyone is heard',
          () => [sharer, inside].every(
            (one) => one.service.state.value.people.every(
              (person) => person.isEncrypted,
            ),
          ),
        );

        // It is nobody's voice.
        for (final one in [sharer, inside]) {
          final people = one.service.state.value.people;
          expect(people, hasLength(2));
          expect(people.every((person) => person.isEncrypted), isTrue);
          expect(one.service.state.value.overdue, isEmpty);
        }

        // It goes on after the microphone was opened anew.
        await sharer.service.setNoiseSuppression(NoiseSuppression.builtIn);
        await _until('it stops', () => !inside.watched.hasSound);
        await _until('it is back', () => inside.watched.hasSound);

        final heard = inside.soundOf(inside.service.room, isShare: true)!;
        expect(heard.mediaStreamTrack.enabled, isTrue);
        await inside.service.setDeafened(true);
        expect(heard.mediaStreamTrack.enabled, isFalse);
        await inside.service.setDeafened(false);
        expect(heard.mediaStreamTrack.enabled, isTrue);

        await sharer.service.stopShare();
        await _until(
          'it is over',
          () => inside.watched.end == WatchEnd.over,
          inside._describe,
        );
        expect(inside.watched.hasSound, isFalse);
        await _until(
          'the track is gone',
          () => sharer.service.room!.localParticipant!.audioTrackPublications
              .every((one) => one.source == TrackSource.microphone),
        );
      },
      skip: withSharePart && _sharePart == null,
    );
  }

  testWidgets('a moderator who mutes someone ends the sound of their share', (
    tester,
  ) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share(withSound: true);
    await viewer.watch(sharer, call.channel);
    await _until('there is sound', () => viewer.watched.hasSound);
    await call.moderate('PUT', sharer.id, 'mute');
    await _until('it ends', () => !viewer.watched.hasSound);
    await _until(
      'they are told',
      () => sharer.service.state.value.shareNotice != null,
    );
    await viewer.expectPictures();
  });

  testWidgets('10. the picture goes on while the Null9 server is away', (
    tester,
  ) async {
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share();
    await inside.watch(sharer, call.channel);
    await outside.watch(sharer, call.channel);
    for (final one in [sharer, inside, outside]) {
      one
        ..hasServer = false
        ..socket!.close();
    }
    await Future<void>.delayed(const Duration(seconds: 4));
    await inside.expectPictures();
    await outside.expectPictures();
    for (final one in [sharer, inside, outside]) {
      one.hasServer = true;
    }
    await _until(
      'everyone is back',
      () => [
        sharer,
        inside,
        outside,
      ].every((one) => one.session.liveStatus.value.isConnected),
    );
    await Future<void>.delayed(const Duration(seconds: 3));
    await inside.sees(sharer);
    await outside.sees(sharer);
    expect(sharer.viewersOfOwn, {inside.id, outside.id});
    final late = await person();
    await late.watch(sharer, call.channel);
  });

  testWidgets('someone in another call watches too', (tester) async {
    final sharer = await inCall();
    final attic = await call.anotherChannel();
    final viewer = await person();
    await _until(
      'they know the channel',
      () => viewer.session.server!.channels.any((one) => one.id == attic),
    );
    await viewer.join(attic);
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    expect(viewer.service.state.value.isPrivate, isTrue);
    expect(viewer.session.callChannel!.id, attic);
    // Nobody hears more than their own call.
    expect(viewer.service.state.value.people, hasLength(1));
    expect(sharer.service.state.value.people, hasLength(1));
  });

  testWidgets('a share ends with the call of whoever shares', (tester) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    await sharer.session.leaveCall();
    await _until(
      'it is over',
      () => viewer.watched.end != null,
      viewer._describe,
    );
    expect(viewer.watched.hasPicture, isFalse);
    expect(sharer.own, isNull);
  });

  group('the share part', () {
    late _Person viewer;
    late _Person sharer;

    void testShare(String name, Future<void> Function() body) =>
        testWidgets(name, (tester) async {
          viewer = await inCall();
          sharer = await inCall(withSharePart: true);
          await sharer.share();
          await viewer.watch(sharer, call.channel);
          await body();
        }, skip: _sharePart == null);

    Future<int> program() async {
      final found = await Process.run('pgrep', [
        '-P',
        '$pid',
        '-f',
        _sharePart!,
      ]);
      return int.parse((found.stdout as String).trim());
    }

    bool isRunning(int program) => Directory('/proc/$program').existsSync();
    bool isOver() =>
        viewer.watched.end == WatchEnd.over && !viewer.watched.hasPicture;

    testShare('can share again, and shows the person once', () async {
      for (final one in [viewer, sharer]) {
        expect(one.service.state.value.people, hasLength(2));
      }
      await sharer.service.stopShare();
      expect(sharer.service.state.value.shares, isEmpty);
      expect(sharer.service.state.value.shareNotice, isNull);
      await _until('it is gone', isOver, viewer._describe);
      await sharer.share();
      await viewer.watch(sharer, call.channel);
    });

    testShare('keeps to the speed that was chosen', () async {
      await sharer.service.stopShare();
      await _until('it is gone', isOver, viewer._describe);
      await sharer.share(maxKbps: 400);
      await viewer.watch(sharer, call.channel);
      const time = Duration(seconds: 6);
      final before = await viewer.incoming('bytesReceived');
      await Future<void>.delayed(time);
      final bytes = await viewer.incoming('bytesReceived') - before;
      expect(bytes * 8 / time.inMilliseconds, inInclusiveRange(50, 550));
    });

    testShare('stops while there are no keys, and comes back', () async {
      sharer.socket!.pretend({
        'type': 'call_rejoin',
        'channel_id': call.channel,
        'reason': 'out_of_step',
      });
      await _until(
        'it has stopped',
        () => !sharer.service.state.value.shares.single.isEncrypted,
      );
      await _until(
        'it is back',
        () =>
            sharer.service.state.value.isPrivate &&
            sharer.service.state.value.shares.single.isEncrypted,
      );
      await viewer.sees(sharer);
    });

    testShare('ends with the call', () async {
      final running = await program();
      await sharer.session.leaveCall();
      expect(isRunning(running), isFalse);
      await _until('it is gone', isOver, viewer._describe);
    });

    testShare('ends when a moderator removes the person', () async {
      final running = await program();
      await call.moderate('PUT', sharer.id, 'removal');
      await _until('it is gone', isOver, viewer._describe);
      await _until('the program has ended', () => !isRunning(running));
    });

    testShare('is ended when it hangs, and the person is told', () async {
      final running = await program();
      Process.killPid(running, ProcessSignal.sigstop);
      await _until('it has ended', () => !isRunning(running));
      await _until(
        'they are told',
        () => sharer.service.state.value.shareNotice != null,
      );
      expect(sharer.service.state.value.shares, isEmpty);
      expect(sharer.service.state.value.isPrivate, isTrue);
      await _until('it is gone', isOver, viewer._describe);
    });
  });
}
