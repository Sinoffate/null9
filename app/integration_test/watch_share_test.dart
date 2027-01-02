// Watching shares with real pictures: a real Null9 server, a real media server, and the
// app from its session down. The README says how to run it. The numbers in the names are
// those of "How it is tested" in docs/watch-keys.md.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart'
    show
        RemoteTrack,
        RemoteTrackPublication,
        Room,
        RoomReconnectedEvent,
        RoomDebugMethods,
        TrackSource,
        TrackType;
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/kept_streams.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/call/watch_connection.dart';
import 'package:null9/call/watching.dart';

import 'test_server.dart';
import 'tones.dart';
import 'two_microphones.dart';
import 'watch_person.dart';

String _inWords(StreamDetails one) =>
    '${one.width}x${one.height}, ${one.frameRate} pictures, ${one.kbps} kbps, '
    '${one.roundTrip}, held ${one.held}, lost ${one.lost}, skipped '
    '${one.skipped}, ${one.codec}, hardware ${one.usesHardware}, '
    '${one.trouble}';

/// Waits until the whole picture that [viewer] gets has this color, about.
Future<void> _untilAllIs(WatchPerson viewer, (int, int, int) color) async {
  final (red, green, blue) = color;
  var seen = '';
  for (var i = 0; i < 50; i++) {
    final track = viewer.watching.trackOf(viewer.watched)!.mediaStreamTrack;
    final bytes = (await track.captureFrame()).asUint8List();
    final image = (await (await ui.instantiateImageCodec(
      bytes,
    )).getNextFrame()).image;
    final pixels = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    var isRight = true;
    for (var at = 0; at < pixels.length; at += 4 * 97) {
      final off = [
        (pixels[at] - red).abs(),
        (pixels[at + 1] - green).abs(),
        (pixels[at + 2] - blue).abs(),
      ];
      if (off.every((one) => one < 24)) continue;
      isRight = false;
      seen = '${pixels.sublist(at, at + 3)} at ${at ~/ 4}';
      break;
    }
    if (isRight) return;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  fail('There is something else: $seen');
}

/// The voice that a test makes up.
class _Heard {
  Duration now = const Duration(hours: 1);
  int received = 1000000;
  int lost = 0;
}

final _heard = _Heard();

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<WatchPerson> people;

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

  Future<WatchPerson> person({
    bool withSharePart = false,
    String? onCard,
  }) async {
    final one = await WatchPerson.start(
      await call.person(),
      withSharePart: withSharePart,
      onCard: onCard,
    );
    people.add(one);
    return one;
  }

  Future<WatchPerson> inCall({
    bool withSharePart = false,
    String? onCard,
    NoiseSuppression? noise,
  }) async {
    final one = await person(withSharePart: withSharePart, onCard: onCard);
    if (noise != null) await one.service.setNoiseSuppression(noise);
    await one.join(call.channel);
    await until(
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
          await until(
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

          // Both ends can measure it, apart from a share by the share part.
          Future<StreamDetails> measured(Stream<StreamDetails?> from) => from
              .where((one) => one?.kbps != null && one?.lost != null)
              .cast<StreamDetails>()
              .first
              .timeout(const Duration(seconds: 20));
          for (final one in [inside, outside]) {
            final details = await measured(one.watching.detailsOf(one.watched));
            debugPrint('received: ${_inWords(details)}');
            expect(details.height, greaterThan(100));
            expect(details.kbps, greaterThan(0));
            expect(details.roundTrip, isNotNull);
            expect(details.codec, 'VP8');
            expect(details.usesHardware, isFalse);
          }
          final sent = sharer.service.detailsOf(
            sharer.service.state.value.shares.singleWhere((one) => one.isMine),
          );
          if (withSharePart) {
            expect(sent, isNull);
          } else {
            final details = await measured(sent!);
            debugPrint('sent: ${_inWords(details)}');
            expect(details.height, greaterThan(100));
            expect(details.kbps, greaterThan(0));
            expect(details.roundTrip, isNotNull);
          }

          // Taking someone out does not touch the others.
          sharer.watching.takeOut(outside.id);
          await until(
            'they are out',
            () => outside.watched.end == WatchEnd.takenOut,
            outside.describe,
          );
          expect(outside.watched.hasPicture, isFalse);
          await until(
            'the list says so',
            () => sharer.viewersOfOwn.length == 1,
          );
          await inside.expectPictures();
          expect(inside.service.state.value.people, hasLength(2));

          await sharer.service.stopShare();
          await until(
            'it is over',
            () => inside.watched.end == WatchEnd.over,
            inside.describe,
          );
          expect(sharer.own, isNull);
        });

        testWidgets('the pause card covers it, also for who comes later', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final inside = await inCall();
          final outside = await person();
          await sharer.share();
          for (final viewer in [inside, outside]) {
            await viewer.watch(sharer, call.channel);
            expect(viewer.watched.isPausedBySharer, isFalse);
          }
          Covering covering() => sharer.service.state.value.covering;
          await outside.pointsFor(sharer);

          sharer.service.cover(const Cover(color: CoverColor(200, 30, 90)));
          expect(sharer.watching.ownDot.value, isNull);
          expect(await outside.dotArrives(sharer), isFalse);
          expect(outside.watched.turn, PointingTurn.resting);
          await until('it is covered', () => covering().isDone);
          expect(covering(), withSharePart ? Covering.shown : Covering.stopped);
          final late = await person();
          if (withSharePart) await late.watch(sharer, call.channel);
          for (final viewer in [inside, outside, if (withSharePart) late]) {
            if (withSharePart) {
              expect(viewer.watched.isPausedBySharer, isFalse);
              await _untilAllIs(viewer, (200, 30, 90));
            } else {
              await until(
                'they see that it is paused',
                () => viewer.watched.isPausedBySharer,
              );
              // Only blank pictures were left.
              await Future<void>.delayed(const Duration(seconds: 1));
              final before = await viewer.pictures();
              await Future<void>.delayed(const Duration(seconds: 2));
              expect(await viewer.pictures(), lessThan(before + 3));
            }
          }
          if (!withSharePart) {
            late.watching.watch(call.channel, sharer.id);
            await until('they are told', () => late.watched.isPausedBySharer);
          }

          // New keys for everyone change nothing.
          await late.join(call.channel);
          await until(
            'they are in the call',
            () => late.service.state.value.isPrivate,
          );
          expect(covering().isDone, isTrue);

          sharer.service.cover(null);
          expect(covering(), Covering.off);
          for (final viewer in [inside, outside, late]) {
            await until(
              'it is back',
              () => !viewer.watched.isPausedBySharer,
              viewer.describe,
            );
            await viewer.sees(sharer);
          }
          expect(await outside.dotArrives(sharer), isTrue);

          // The next share starts without the card.
          sharer.service.cover(const Cover(color: CoverColor(200, 30, 90)));
          await sharer.service.stopShare();
          await until('it is over', () => inside.watched.end == WatchEnd.over);
          await sharer.share();
          expect(covering(), Covering.off);
          await inside.watch(sharer, call.channel);
          expect(inside.watched.isPausedBySharer, isFalse);
          await inside.pointsFor(sharer);
        });

        testWidgets('a viewer comes into the call and leaves it again', (
          tester,
        ) async {
          final sharer = await inCall(withSharePart: withSharePart);
          final viewer = await person();
          await sharer.share();
          await viewer.watch(sharer, call.channel);
          await viewer.join(call.channel);
          await until(
            'they are in the call',
            () => viewer.service.state.value.isPrivate,
          );
          await viewer.sees(sharer);
          await until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => one.isInCall),
          );
          await viewer.session.leaveCall();
          await until(
            'they are out of the call',
            () => viewer.service.state.value.phase == CallPhase.idle,
          );
          await viewer.sees(sharer);
          await until(
            'the sharer sees that',
            () => sharer.own!.viewers.every((one) => !one.isInCall),
          );
        });
      },
      skip: withSharePart && sharePart == null
          ? 'NULL9_SHARE_PART is not set.'
          : false,
    );
  }

  testWidgets('1, 2. nobody can open what is not for them', (tester) async {
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share();

    // Only a blank picture leaves while nobody watches.
    bool isOpen() => sharer
        .service
        .room!
        .localParticipant!
        .videoTrackPublications
        .single
        .track!
        .mediaStreamTrack
        .enabled;
    expect(isOpen(), isFalse);
    await outside.watch(sharer, call.channel);
    expect(isOpen(), isTrue);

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

    final voice = await force(alone, TrackType.AUDIO);
    await untilMoreThan(voice, 'packetsReceived', 200);
    expect(await countOf(voice, 'totalAudioEnergy'), 0);
    final heard = got(inside.service.room!, TrackType.AUDIO).first.track!;
    await untilMoreThan(heard, 'totalAudioEnergy', 0);

    final picture = await force(inside.service.room!, TrackType.VIDEO);
    await untilMoreThan(picture, 'packetsReceived', 100);
    expect(await countOf(picture, 'framesDecoded'), 0);
    await outside.expectPictures();
  });

  testWidgets('the last seconds of a share are kept while it may be shown', (
    tester,
  ) async {
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share();
    await inside.watch(sharer, call.channel);
    await outside.watch(sharer, call.channel);
    KeptNow? keptBy(WatchPerson one) => one.watching.keptOf(one.watched);

    // Nothing is kept unasked.
    expect(keptBy(inside), isNull);
    expect(keptBy(outside), isNull);
    final keyFrames = await outside.incoming('keyFramesDecoded');
    for (final one in [inside, outside]) {
      one.watching.keep(one.watched, isKept: true);
      await until(
        'twelve seconds are kept',
        () => (keptBy(one)?.length ?? Duration.zero).inSeconds >= 12,
        () => '${keptBy(one)}',
      );
      debugPrint('kept: ${keptBy(one)}');
      expect(keptBy(one)!.pictures, greaterThan(20));
      expect(keptBy(one)!.bytes, lessThan(KeptStreams.bytes));
      await one.expectPictures();
    }
    // The buffer asks for them.
    expect(
      await outside.incoming('keyFramesDecoded'),
      greaterThan(keyFrames + 2),
    );

    // Whoever pauses a share takes back what was kept of it.
    sharer.service.cover(const Cover(color: CoverColor(200, 30, 90)));
    for (final one in [inside, outside]) {
      await until('it is paused', () => one.watched.isPausedBySharer);
      expect(keptBy(one), isNull);
    }
    sharer.service.cover(null);
    for (final one in [inside, outside]) {
      await until(
        'twelve seconds are kept again',
        () => (keptBy(one)?.length ?? Duration.zero).inSeconds >= 12,
        () => '${keptBy(one)}',
      );
    }

    // Coming into the call, the picture moves to another connection, and starts anew.
    final before = keptBy(outside)!.length;
    await outside.join(call.channel);
    await until(
      'it starts again',
      () => keptBy(outside) != null && keptBy(outside)!.length < before,
    );
    await until('it fills', () => keptBy(outside)!.pictures > 20);

    sharer.watching.takeOut(outside.id);
    await until(
      'they are out',
      () => outside.watched.end == WatchEnd.takenOut,
      outside.describe,
    );
    expect(keptBy(outside), isNull);

    inside.watching.keep(inside.watched, isKept: false);
    expect(keptBy(inside), isNull);
    inside.watching.keep(inside.watched, isKept: true);
    await until('it fills', () => (keptBy(inside)?.pictures ?? 0) > 20);
    await sharer.service.stopShare();
    await until(
      'it is over',
      () => inside.watched.end == WatchEnd.over,
      inside.describe,
    );
    expect(keptBy(inside), isNull);
  });

  testWidgets('a voice stays clean while the share has sound', (tester) async {
    await addMicrophoneInRoom('Null9TestVoice');
    // Steady, so the noise suppression takes it for noise.
    await play('Null9TestVoiceRoom', left: 440, right: 440, isOwn: true);
    await chooseForSystem('Null9TestVoice');
    await addSpeaker('Null9TestSpeaker');
    await chooseSpeaker('Null9TestSpeaker');
    await addSpeaker('Null9TestGame');
    await play('Null9TestGame', left: 1000, right: 1500, isOwn: false);
    final sharer = await inCall(noise: NoiseSuppression.off);
    final inside = await inCall(noise: NoiseSuppression.off);
    await inside.service.setMuted(true);
    Future<double> loudness() async {
      await Future<void>.delayed(const Duration(seconds: 4));
      final heard = await tonesOf(
        inside.soundOf(inside.service.room, isShare: false)!,
      );
      debugPrint('voice: $heard');
      return heard[440]!.$1;
    }

    expect(await loudness(), greaterThan(1000));
    await sharer.service.setNoiseSuppression(NoiseSuppression.strong);
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(await loudness(), lessThan(300));

    await sharer.share(withSound: true);
    await inside.watch(sharer, call.channel);
    await until('there is sound', () => inside.watched.hasSound);
    inside.watching.setVolume(inside.watched, 0);
    expect(await loudness(), lessThan(300));
  });

  // Nothing else may play on this machine meanwhile.
  for (final withSharePart in [false, true]) {
    testWidgets(
      'the sound of a share, ${withSharePart ? 'beside the share part' : 'from the app'}',
      (tester) async {
        await addMicrophoneInRoom('Null9TestVoice');
        await play('Null9TestVoiceRoom', left: 440, right: 440, isOwn: true);
        await chooseForSystem('Null9TestVoice');
        // Or the microphone would hear what the others say.
        await addSpeaker('Null9TestSpeaker');
        await chooseSpeaker('Null9TestSpeaker');
        await addSpeaker('Null9TestGame');
        await play('Null9TestGame', left: 1000, right: 1500, isOwn: false);
        // Anything else would take a steady tone for noise.
        const noise = NoiseSuppression.off;
        final sharer = await inCall(withSharePart: withSharePart, noise: noise);
        final inside = await inCall(noise: noise);
        final outside = await person();
        await sharer.share(withSound: true);
        await inside.watch(sharer, call.channel);
        await outside.watch(sharer, call.channel);
        for (final one in [inside, outside]) {
          await until(
            'there is sound',
            () => one.watched.hasSound,
            () =>
                '${sharer.service.state.value.shareNotice} '
                '${sharer.service.room?.localParticipant?.trackPublications.values.map((one) => '${one.source} ${one.name} ${one.track?.mediaStreamTrack.enabled}')}',
          );
        }
        expect(sharer.service.state.value.shareNotice, isNull);
        // Its sound is kept with it, also for someone who turned it down.
        outside.watching
          ..setVolume(outside.watched, 0)
          ..keep(outside.watched, isKept: true);
        await until(
          'sound is kept',
          () =>
              (outside.watching.keptOf(outside.watched)?.samples ?? 0) > 100000,
          () => '${outside.watching.keptOf(outside.watched)}',
        );
        outside.watching.setVolume(outside.watched, 1);
        await Future<void>.delayed(const Duration(seconds: 3));

        final alone =
            (outside.watching.connectionTo(call.channel)! as WatchConnection)
                .room;
        for (final room in [inside.service.room, alone]) {
          final tones = await tonesOf(inside.soundOf(room, isShare: true)!);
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
        // Under the pause card, the computer is silent unless the person keeps its sound.
        const color = CoverColor(200, 30, 90);
        for (final (cover, isHeard) in [
          (const Cover(color: color), false),
          (const Cover(color: color, keepsSound: true), true),
          (const Cover(color: color), false),
          (null, true),
        ]) {
          sharer.service.cover(cover);
          await until(
            'the card is as asked',
            () => sharer.service.state.value.covering.isDone == (cover != null),
          );
          await Future<void>.delayed(const Duration(seconds: 2));
          final tones = await tonesOf(
            inside.soundOf(inside.service.room, isShare: true)!,
          );
          debugPrint('share, covered by $cover: $tones');
          expect(tones[1000]!.$1, isHeard ? greaterThan(3000) : lessThan(5));
          expect(inside.watched.end, isNull);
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
        final voice = await tonesOf(
          inside.soundOf(inside.service.room, isShare: false)!,
        );
        debugPrint('voice: $voice');
        expect(voice[440]!.$1, greaterThan(1000));
        expect(voice[1000]!.$1, lessThan(5));

        await inside.service.setMuted(false);
        await until(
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
        await until('it stops', () => !inside.watched.hasSound);
        await until('it is back', () => inside.watched.hasSound);

        final heard = inside.soundOf(inside.service.room, isShare: true)!;
        expect(heard.mediaStreamTrack.enabled, isTrue);
        await inside.service.setDeafened(true);
        expect(heard.mediaStreamTrack.enabled, isFalse);
        await inside.service.setDeafened(false);
        expect(heard.mediaStreamTrack.enabled, isTrue);

        await sharer.service.stopShare();
        await until(
          'it is over',
          () => inside.watched.end == WatchEnd.over,
          inside.describe,
        );
        expect(inside.watched.hasSound, isFalse);
        await until(
          'the track is gone',
          () => sharer.service.room!.localParticipant!.audioTrackPublications
              .every((one) => one.source == TrackSource.microphone),
        );
      },
      skip: withSharePart && sharePart == null,
    );
  }

  // Nothing else may play on this machine meanwhile.
  testWidgets('only the sound of a share, and its picture again', (
    tester,
  ) async {
    await addSpeaker('Null9TestSpeaker');
    await chooseSpeaker('Null9TestSpeaker');
    await addSpeaker('Null9TestGame');
    await play('Null9TestGame', left: 1000, right: 1500, isOwn: false);
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share(withSound: true);
    await inside.watch(sharer, call.channel);
    await outside.watch(sharer, call.channel);
    final everyone = {inside.id, outside.id};
    for (final one in [inside, outside]) {
      await until('there is sound', () => one.watched.hasSound);
    }
    await until(
      'all are on the list',
      () => setEquals(sharer.viewersOfOwn, everyone),
    );
    // The estimate of the connection settles first.
    await Future<void>.delayed(const Duration(seconds: 5));

    for (final one in [inside, outside]) {
      final name = one == inside ? 'inside' : 'outside';
      final room = one == inside
          ? one.service.room
          : (one.watching.connectionTo(call.channel)! as WatchConnection).room;
      final sound = one.soundOf(room, isShare: true)!;
      Future<double> kbps() async {
        final before = await allBytes(sound);
        await Future<void>.delayed(const Duration(seconds: 2));
        return (await allBytes(sound) - before) * 8 / 2000;
      }

      Future<void> stayOnTheList() async {
        for (final who in [sharer.viewersOfOwn, one.viewersOfWatched]) {
          expect(who, everyone);
        }
      }

      final whole = await kbps();
      var alone = 0.0;
      late Duration back;
      final gap = await longestGap(sound, 1000, () async {
        one.watching.closePicture(one.watched);
        expect(one.watched.isOnlySound, isTrue);
        await until('the picture is gone', () => !one.watched.hasPicture);
        await Future<void>.delayed(const Duration(seconds: 1));
        alone = await kbps();
        expect(one.watched.isComplete, isTrue);
        await stayOnTheList();
        final time = Stopwatch()..start();
        one.watching.openPicture(one.watched);
        await until(
          'there is a picture',
          () => one.watched.hasPicture,
          one.describe,
        );
        // A track alone shows nothing yet.
        while (await one.pictures() == 0) {
          expect(time.elapsed, lessThan(const Duration(seconds: 20)));
        }
        back = time.elapsed;
        await Future<void>.delayed(const Duration(seconds: 1));
      });
      debugPrint(
        '$name: ${whole.round()} kbps with the picture, ${alone.round()} '
        'without, back after ${back.inMilliseconds} ms, longest gap in the '
        'sound ${gap.inMilliseconds} ms',
      );
      // The sound of the share and of the call take less than this.
      expect(alone, lessThan(400));
      expect(whole, greaterThan(2 * alone));
      expect(gap, lessThanOrEqualTo(const Duration(milliseconds: 20)));
      expect(back, lessThan(const Duration(seconds: 2)));
      // It is the same sound, and not one that came anew.
      expect(one.soundOf(room, isShare: true), same(sound));
      await stayOnTheList();
      await one.expectPictures();
    }
  });

  testWidgets('a moderator who mutes someone ends the sound of their share', (
    tester,
  ) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share(withSound: true);
    await viewer.watch(sharer, call.channel);
    await until('there is sound', () => viewer.watched.hasSound);
    await call.moderate('PUT', sharer.id, 'mute');
    await until('it ends', () => !viewer.watched.hasSound);
    await until(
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
    await until(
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
    await until(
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

  testWidgets('someone in the call watches three shares at once', (
    tester,
  ) async {
    final viewer = await inCall();
    final sharers = [for (var i = 0; i < 3; i++) await inCall()];
    for (final sharer in sharers) {
      await sharer.share(maxKbps: 1000);
      await until(
        'there is something to watch',
        () => viewer.watching.canWatch(call.channel, sharer.id),
      );
      viewer.watching.watch(call.channel, sharer.id);
    }
    List<WatchedShare> open() => viewer.watching.state.value.watched;
    Future<num> decoded(WatchedShare share) => countOf(
      viewer.watching.trackOf(share) as RemoteTrack?,
      'framesDecoded',
    );

    /// All of them get new pictures.
    Future<void> allMove(int count) async {
      await until(
        'there are $count pictures',
        () => open().where((one) => one.hasPicture).length == count,
        viewer.describe,
      );
      final moving = open().where((one) => one.hasPicture).toList();
      final before = [for (final one in moving) await decoded(one)];
      await Future<void>.delayed(const Duration(seconds: 5));
      for (final (i, one) in moving.indexed) {
        final now = await decoded(one);
        debugPrint('${one.name}: ${now - before[i]} pictures in 5 seconds');
        expect(now, greaterThan(before[i] + 5));
      }
    }

    await allMove(3);
    expect(viewer.service.state.value.isPrivate, isTrue);

    // Far ahead of the real clock, so that the real looks change nothing.
    void hear(int looks, {required int losing}) {
      for (var i = 0; i < looks; i++) {
        _heard.now += const Duration(seconds: 2);
        _heard.received += 1000 - losing;
        _heard.lost += losing;
        viewer.watching.lookAtVoice(
          now: _heard.now,
          delay: null,
          received: _heard.received,
          lost: _heard.lost,
        );
      }
    }

    hear(3, losing: 0);
    hear(2, losing: 300);
    expect([for (final one in open()) one.isPaused], [false, false, true]);
    await allMove(2);
    hear(8, losing: 0);
    expect(open().any((one) => one.isPaused), isFalse);
    await allMove(3);

    // One that is closed leaves the others alone.
    viewer.watching.close(open()[1]);
    await until('they are off the list', () => sharers[1].viewersOfOwn.isEmpty);
    await allMove(2);
  });

  testWidgets('a share comes back after the connection was rebuilt', (
    tester,
  ) async {
    final sharer = await inCall();
    final inside = await inCall();
    final outside = await person();
    await sharer.share();
    for (final viewer in [inside, outside]) {
      await viewer.watch(sharer, call.channel);
    }
    final alone = outside.watching.connectionTo(call.channel)!;
    for (final (viewer, room) in [
      (inside, inside.service.room!),
      (outside, (alone as WatchConnection).room!),
    ]) {
      // More than once, because people move between networks all day.
      for (var i = 0; i < 2; i++) {
        final events = room.createListener();
        final rebuilt = events.waitFor<RoomReconnectedEvent>(
          duration: const Duration(seconds: 20),
        );
        await room.sendSimulateScenario(fullReconnect: true);
        await rebuilt;
        await events.dispose();
        await viewer.sees(sharer);
      }
    }
  });

  testWidgets('people see a share again of someone who comes back', (
    tester,
  ) async {
    final viewer = await inCall();
    final sharer = await person();
    for (var i = 0; i < 3; i++) {
      await sharer.join(call.channel);
      await until(
        'they are in the call',
        () => sharer.service.state.value.isPrivate,
      );
      for (var j = 0; j < 2; j++) {
        await sharer.share();
        await viewer.watch(sharer, call.channel);
        await sharer.service.stopShare();
        await until(
          'share $j of visit $i ends',
          () => viewer.watched.end == WatchEnd.over,
          viewer.describe,
        );
      }
      await sharer.session.leaveCall();
      await until(
        'they are gone',
        () => viewer.service.state.value.people.length == 1,
      );
    }
  });

  testWidgets('someone sees that they share while the keys begin anew', (
    tester,
  ) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    final state = sharer.service.state;
    bool isListed() => state.value.shares.any((one) => one.isMine);
    var wasMissing = false;
    void look() => wasMissing |= !isListed();
    state.addListener(look);
    String group() =>
        sharer.session.callers(call.channel)[sharer.id]!.watchGroups.single;
    final before = group();
    void loseGroup() => sharer.socket!.pretend({
      'type': 'watch_ended',
      'group_id': group(),
      'reason': 'gone',
    });
    loseGroup();
    await until('there is a new group', () => group() != before);
    await viewer.sees(sharer);
    state.removeListener(look);
    expect(wasMissing, isFalse);

    // They can also stop it right then, and it does not come back.
    loseGroup();
    await Future<void>.delayed(Duration.zero);
    await sharer.service.stopShare();
    expect(isListed(), isFalse);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(isListed(), isFalse);
    expect(sharer.own, isNull);
    expect(sharer.service.room!.localParticipant!.videoTrackPublications, []);
  });

  testWidgets('a share ends with the call of whoever shares', (tester) async {
    final sharer = await inCall();
    final viewer = await person();
    await sharer.share();
    await viewer.watch(sharer, call.channel);
    await sharer.session.leaveCall();
    await until(
      'it is over',
      () => viewer.watched.end != null,
      viewer.describe,
    );
    expect(viewer.watched.hasPicture, isFalse);
    expect(sharer.own, isNull);
  });

  group('the encoder of a graphics card', () {
    ShareEncoder? encoderOf(WatchPerson one) =>
        one.service.state.value.shareEncoder;

    testWidgets('sends the share, and the processor takes over', (
      tester,
    ) async {
      final viewer = await inCall();
      final sharer = await inCall(onCard: cardFor(15));
      expect(await sharer.service.shareEncoders(), {
        ShareEncoder.nvenc: {ShareFormat.av1},
      });
      await sharer.share();
      expect(encoderOf(sharer), ShareEncoder.nvenc);
      await viewer.watch(sharer, call.channel);
      await until(
        'the processor takes over',
        () => encoderOf(sharer) == ShareEncoder.processor,
      );
      await until(
        'it is sent again',
        () => sharer.service.state.value.shares.single.isEncrypted,
      );
      await viewer.sees(sharer);
      expect(sharer.service.state.value.shareNotice, isNull);
      await sharer.service.stopShare();
      expect(sharer.service.state.value.shares, isEmpty);
    }, skip: sharePart == null);

    testWidgets('sends AV1 while everyone who watches can play it', (
      tester,
    ) async {
      final viewer = await inCall();
      final sharer = await inCall(onCard: cardFor(600));
      Future<void> comesAs(WatchPerson one, String codec) async {
        await one.watching
            .detailsOf(one.watched)
            .firstWhere((details) => details?.codec == codec)
            .timeout(const Duration(seconds: 50));
        await one.sees(sharer);
      }

      await sharer.share(format: ShareFormat.av1);
      await viewer.watch(sharer, call.channel);
      await comesAs(viewer, 'AV1');

      // As an older app, or one on Android.
      final older = await person();
      ShareFormat.playedHere.forEach(older.watching.cannotPlay);
      await older.watch(sharer, call.channel);
      await comesAs(older, 'H264');
      await comesAs(viewer, 'H264');
      older.watching.close(older.watched);
      await comesAs(viewer, 'AV1');
    }, skip: sharePart == null);

    testWidgets('goes to H.264 when someone can not play AV1 after all', (
      tester,
    ) async {
      final viewer = await inCall();
      final sharer = await inCall(onCard: cardFor(600));
      await sharer.share(format: ShareFormat.av1);
      await viewer.watch(sharer, call.channel);
      viewer.watching.watches.single.cannotPlay(ShareFormat.av1);
      await viewer.watching
          .detailsOf(viewer.watched)
          .firstWhere((details) => details?.codec == 'H264')
          .timeout(const Duration(seconds: 20));
      await viewer.sees(sharer);
    }, skip: sharePart == null);

    testWidgets('leaves the share to the kit if it can not capture', (
      tester,
    ) async {
      final viewer = await inCall();
      final sharer = await inCall(onCard: cardThatFails());
      await sharer.share();
      expect(encoderOf(sharer), ShareEncoder.processor);
      expect(sharer.service.state.value.shareNotice, isNull);
      await viewer.watch(sharer, call.channel);
    });
  });

  group('the share part', () {
    late WatchPerson viewer;
    late WatchPerson sharer;

    void testShare(String name, Future<void> Function() body) =>
        testWidgets(name, (tester) async {
          viewer = await inCall();
          sharer = await inCall(withSharePart: true);
          await sharer.share();
          await viewer.watch(sharer, call.channel);
          await body();
        }, skip: sharePart == null);

    Future<int> program() async {
      final found = await Process.run('pgrep', [
        '-P',
        '$pid',
        '-f',
        sharePart!,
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
      await until('it is gone', isOver, viewer.describe);
      await sharer.share();
      await viewer.watch(sharer, call.channel);
    });

    testShare('keeps to the speed that was chosen', () async {
      await sharer.service.stopShare();
      await until('it is gone', isOver, viewer.describe);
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
      await until(
        'it has stopped',
        () => !sharer.service.state.value.shares.single.isEncrypted,
      );
      await until(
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
      await until('it is gone', isOver, viewer.describe);
    });

    testShare('ends when a moderator removes the person', () async {
      final running = await program();
      await call.moderate('PUT', sharer.id, 'removal');
      await until('it is gone', isOver, viewer.describe);
      await until('the program has ended', () => !isRunning(running));
    });

    testShare('is ended when it hangs, and the person is told', () async {
      final running = await program();
      Process.killPid(running, ProcessSignal.sigstop);
      await until('it has ended', () => !isRunning(running));
      await until(
        'they are told',
        () => sharer.service.state.value.shareNotice != null,
      );
      expect(sharer.service.state.value.shares, isEmpty);
      expect(sharer.service.state.value.isPrivate, isTrue);
      await until('it is gone', isOver, viewer.describe);
    });
  });
}
