// The voice of someone who shares, for those who only watch, with real sound: a real Null9
// server, a real media server, and the app from its session down. The README says how to run
// it. Nothing else may play on this machine meanwhile. The numbers in the names are those of
// "How it is tested" in docs/watch-keys.md.
@Timeout(Duration(minutes: 3))
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show Room, TrackSource;
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/call/watch_connection.dart';
import 'package:null9/call/watching_shares.dart';

import 'test_server.dart';
import 'tones.dart';
import 'two_microphones.dart';
import 'watch_person.dart';

/// A viewer's keys, with those for the voice and the sound of the share the wrong way round.
class _MixedUp implements ListenerGroup {
  _MixedUp(this._real);

  final ListenerGroup _real;

  @override
  Uint8List soundKey() => _real.voiceKey();
  @override
  Uint8List voiceKey() => _real.soundKey();
  @override
  Uint8List mediaKey() => _real.mediaKey();
  @override
  HeardPointing hear({required List<int> message}) =>
      _real.hear(message: message);
  @override
  Uint8List point({PointerSpot? spot}) => _real.point(spot: spot);
  @override
  Uint32List code() => _real.code();
  @override
  Uint8List confirmationTag() => _real.confirmationTag();
  @override
  int epoch() => _real.epoch();
  @override
  List<CallMember> members() => _real.members();
  @override
  Uint32List personCode({required String other}) =>
      _real.personCode(other: other);
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) =>
      _real.receiveCommit(epoch: epoch, commit: commit);
  @override
  void setProposals({required int epoch, required List<Uint8List> proposals}) =>
      _real.setProposals(epoch: epoch, proposals: proposals);
  @override
  TerminalNews open({required List<int> message}) =>
      _real.open(message: message);
  @override
  void stop() => _real.stop();
  @override
  void dispose() => _real.dispose();
  @override
  bool get isDisposed => _real.isDisposed;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<WatchPerson> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
    await addMicrophoneInRoom('Null9TestVoice');
    await play('Null9TestVoiceRoom', left: 440, right: 440, isOwn: true);
    await chooseForSystem('Null9TestVoice');
    // Or the microphone would hear what the others say.
    await addSpeaker('Null9TestSpeaker');
    await chooseSpeaker('Null9TestSpeaker');
    await addSpeaker('Null9TestGame');
    await play('Null9TestGame', left: 1000, right: 1500, isOwn: false);
  });
  tearDown(() async {
    for (final person in people) {
      await person.service.leave();
      person.session.dispose();
    }
  });

  Future<WatchPerson> person({WatchingShares? watching}) async {
    final one = await WatchPerson.start(
      await call.person(),
      watching: watching,
    );
    // Anything else would take a steady tone for noise.
    await one.service.setNoiseSuppression(NoiseSuppression.off);
    people.add(one);
    return one;
  }

  Future<void> join(WatchPerson one) async {
    await one.join(call.channel);
    await until(
      'they are in the call',
      () => one.service.state.value.isPrivate,
      () => '${one.service.state.value.notice} ${one.session.callNotice}',
    );
  }

  Future<void> stream(WatchPerson one, {bool withSound = false}) async {
    await one.session.startStream(
      one.session.server!.channels.firstWhere((it) => it.id == call.channel),
      title: 'Hills',
      source: (await one.service.shareSources()).first,
      frameRate: 30,
      withSound: withSound,
    );
    await until(
      'the stream is on',
      () => one.service.streaming.state.value.phase == StreamPhase.live,
    );
  }

  Future<void> watch(WatchPerson one, WatchPerson sharer) async {
    final id = sharer.service.streaming.state.value.streamId!;
    await until(
      'there is something to watch',
      () => one.watching.canWatchStream(call.channel, id),
    );
    one.watching.watch(call.channel, sharer.id, streamId: id);
    await one.sees(sharer);
  }

  /// What a viewer outside the call gets the share over.
  Room? alone(WatchPerson one) =>
      (one.watching.connectionTo(call.channel) as WatchConnection?)?.room;

  Future<void> hears(WatchPerson one, WatchPerson sharer) => until(
    'the voice is heard',
    () =>
        one.voiceOf(alone(one), sharer)?.track?.mediaStreamTrack.enabled ??
        false,
    () =>
        '${sharer.service.viewerVoice.state.value.notice} '
        '${sharer.service.viewerVoice.state.value.isReady}',
  );

  Future<double> loudness(WatchPerson one, WatchPerson sharer) async =>
      (await tonesOf(one.voiceOf(alone(one), sharer)!.track!))[440]!.$1;

  testWidgets('viewers hear someone who streams outside voice', (tester) async {
    final sharer = await person();
    final viewer = await person();
    await stream(sharer, withSound: true);
    await watch(viewer, sharer);
    await until('there is sound', () => viewer.watched.hasSound);
    final voice = sharer.service.viewerVoice;
    expect(viewer.voiceOf(alone(viewer), sharer), isNull);

    await voice.turnOn();
    await hears(viewer, sharer);
    await until('it is open', () => voice.state.value.isOpen);
    // It is nothing that an older app would take for someone in the call.
    final sent = viewer.voiceOf(alone(viewer), sharer)!;
    expect(sent.source, TrackSource.screenShareAudio);
    expect(sent.name, startsWith('watch-voice:'));
    // Both are in one app here, whose echo removal would take what it plays out of the
    // microphone.
    viewer.watching.setVolume(viewer.watched, 0);
    await Future<void>.delayed(const Duration(seconds: 3));
    final spoken = await tonesOf(sent.track!);
    final shared = await tonesOf(viewer.soundOf(alone(viewer), isShare: true)!);
    debugPrint('voice: $spoken share: $shared');
    expect(spoken[440]!.$1, greaterThan(1000));
    expect(spoken[1000]!.$1, lessThan(5));
    expect(shared[1000]!.$1, greaterThan(3000));
    expect(shared[1500]!.$2, greaterThan(3000));
    expect(shared[440]!.$1, lessThan(5));

    // It goes on after the microphone was opened anew.
    await sharer.service.setNoiseSuppression(NoiseSuppression.builtIn);
    await sharer.service.setNoiseSuppression(NoiseSuppression.off);
    await until('it is back', () => voice.state.value.isOpen);
    await hears(viewer, sharer);
    viewer.watching.setVolume(viewer.watched, 0);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(await loudness(viewer, sharer), greaterThan(1000));

    voice.turnOff();
    expect(voice.microphone, isNull);
    await until(
      'it is gone',
      () => viewer.voiceOf(alone(viewer), sharer) == null,
    );
    // The rest goes on without it.
    await viewer.expectPictures();
    expect(viewer.watched.hasSound, isTrue);

    await voice.turnOn();
    await hears(viewer, sharer);
    await sharer.service.streaming.stop();
    await until('it ends with the stream', () => !voice.state.value.isOn);
    expect(voice.state.value.notice, isNull);
    expect(voice.canTurnOn, isFalse);
  });

  testWidgets('14. nobody in the call hears the sharer twice', (tester) async {
    final sharer = await person();
    final inside = await person();
    final outside = await person();
    await join(sharer);
    await join(inside);
    await sharer.share();
    await inside.watch(sharer, call.channel);
    await outside.watch(sharer, call.channel);
    final voice = sharer.service.viewerVoice;
    await voice.turnOn();
    await hears(outside, sharer);

    // It is there, and nobody asked for it.
    final there = inside.voiceOf(inside.service.room, sharer)!;
    expect(there.subscribed, isFalse);
    expect(inside.watched.hasSound, isFalse);
    // They know that viewers hear a microphone among them.
    final state = inside.service.state.value;
    expect(
      [for (final id in state.heardByViewers) id.split(':').first],
      [sharer.id],
    );
    expect(state.people, hasLength(2));
    expect(state.overdue, isEmpty);

    // Muting counts for everyone.
    final heard = outside.voiceOf(alone(outside), sharer)!.track!;
    await untilMoreThan(heard, 'totalAudioEnergy', 0);
    await sharer.service.setMuted(true);
    expect(voice.microphone!.mediaStreamTrack.enabled, isFalse);
    expect(voice.state.value.isOpen, isFalse);
    // The media server answers a moment later.
    await Future<void>.delayed(const Duration(seconds: 1));
    await sharer.service.setMuted(false);
    await until('it is open again', () => voice.state.value.isOpen);

    // Only for viewers.
    voice.turnOff();
    await until(
      'the sign is gone',
      () => inside.service.state.value.heardByViewers.isEmpty,
    );
    expect(sharer.service.state.value.isMuted, isFalse);
    await voice.turnOn();
    await hears(outside, sharer);

    // Someone who leaves the call goes on hearing them, and still only once.
    await inside.session.leaveCall();
    await hears(inside, sharer);
    await join(inside);
    await until(
      'it stops',
      () => !(inside.voiceOf(inside.service.room, sharer)?.subscribed ?? true),
    );
    expect(inside.watched.hasSound, isFalse);

    // The server ends it with the right to speak.
    await call.moderate('PUT', sharer.id, 'mute');
    await until('it ends', () => !voice.state.value.isOn);
    expect(voice.state.value.notice, isNotNull);
    await outside.expectPictures();
  });

  testWidgets('it goes on when the sharer joins voice and leaves it', (
    tester,
  ) async {
    final sharer = await person();
    final viewer = await person();
    await stream(sharer);
    await watch(viewer, sharer);
    final voice = sharer.service.viewerVoice;
    await voice.turnOn();
    await hears(viewer, sharer);

    Future<void> isStillHeard() async {
      await until('it is open', () => voice.state.value.isOpen);
      await hears(viewer, sharer);
      final track = viewer.voiceOf(alone(viewer), sharer)!.track!;
      final before = await countOf(track, 'totalAudioEnergy');
      await untilMoreThan(track, 'totalAudioEnergy', before);
    }

    await join(sharer);
    await isStillHeard();
    await sharer.session.leaveCall();
    await isStillHeard();

    // Leaving never opens a microphone that was muted.
    await join(sharer);
    await isStillHeard();
    await sharer.service.setMuted(true);
    await sharer.session.leaveCall();
    expect(voice.state.value.isOn, isFalse);
    await until(
      'it is gone',
      () => viewer.voiceOf(alone(viewer), sharer) == null,
    );
    await viewer.expectPictures();
  });

  testWidgets('14. the voice and the sound open only with their own key', (
    tester,
  ) async {
    final sharer = await person();
    final right = await person();
    final wrong = await person(
      watching: WatchingShares(
        makeAgreement: (host, onChanged) => WatchAgreement(
          host: host,
          onChanged: onChanged,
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
              }) => _MixedUp(
                ListenerGroup.joinShare(
                  device: device,
                  groupId: groupId,
                  serverKey: serverKey,
                  channelId: channelId,
                  sharer: sharer,
                  epoch: epoch,
                  confirmationTag: confirmationTag,
                  welcome: welcome,
                ),
              ),
        ),
      ),
    );
    await stream(sharer, withSound: true);
    await watch(right, sharer);
    await watch(wrong, sharer);
    await sharer.service.viewerVoice.turnOn();
    await hears(right, sharer);
    await until(
      'both arrive',
      () =>
          wrong.voiceOf(alone(wrong), sharer)?.track != null &&
          wrong.soundOf(alone(wrong), isShare: true) != null,
    );
    for (final (one, isRight) in [(right, true), (wrong, false)]) {
      for (final track in [
        one.voiceOf(alone(one), sharer)!.track!,
        one.soundOf(alone(one), isShare: true)!,
      ]) {
        await untilMoreThan(track, 'packetsReceived', 200);
        final energy = await countOf(track, 'totalAudioEnergy');
        expect(energy, isRight ? greaterThan(0) : 0);
        expect(track.mediaStreamTrack.enabled, isRight);
      }
    }
    expect(wrong.watched.hasSound, isFalse);
    // The picture has a key of its own too.
    await wrong.expectPictures();
  });
}
